#!/usr/bin/env python3
"""Bridge between the PowerShell/WPF GUI and an unmodified OpenSW checkout.

This file lives OUTSIDE the OpenSW project. It only inserts the project's
``src`` and ``tools`` folders into ``sys.path`` and calls its public
functions, the same way ``tools/webui.py`` does. Nothing in the project
is written to.

Protocol: one JSON object on stdout. Exit code 0 = ok, 1 = error
(the JSON then carries {"ok": false, "error": "..."}).

Commands:
  check    --opensw <dir>
  preview  --opensw <dir> --input <file> [--parts <file> ...]
  export   --opensw <dir> --input <file> --format <fmt> --out <file>
           [--parts <file> ...]

Formats by input type:
  .SLDPRT  step | parasolid | sketches-step
  .SLDASM  stl | step (exact, needs the part files) | bom-csv
  .SLDDRW  dxf | svg        (multi-sheet -> .zip)
"""

from __future__ import annotations

import argparse
import base64
import contextlib
import csv
import hashlib
import io
import json
import os
import sys
import tempfile
import traceback
import zipfile
import xml.etree.ElementTree as ET
from pathlib import Path


class BridgeError(Exception):
    """Error that also carries log lines for the GUI (STEP report)."""

    def __init__(self, message: str, report_lines: list[str] | None = None):
        super().__init__(message)
        self.report_lines = report_lines or []


def emit(obj: dict) -> None:
    sys.stdout.write(json.dumps(obj, ensure_ascii=True) + "\n")
    sys.stdout.flush()


def setup_paths(opensw: Path) -> None:
    src = opensw / "src"
    tools = opensw / "tools"
    if not (src / "sldprt").is_dir():
        raise FileNotFoundError(
            f"OpenSW project not found at {opensw} (no src/sldprt folder). "
            "Point the GUI at the folder that contains src, tools and README.md."
        )
    for p in (str(src), str(tools)):
        if p not in sys.path:
            sys.path.insert(0, p)


@contextlib.contextmanager
def quiet():
    """Keep library chatter off stdout; the GUI parses stdout as JSON."""
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(buf):
        yield buf


# --- upstream API compatibility -------------------------------------------
# OpenSW renamed its French identifiers to English and moved the export
# functions into assembly_export / drawing_export (2026-12). The GUI may
# point at a checkout from either side of that refactor, so every upstream
# name is resolved through these helpers instead of being hard-coded.

def _import_first(attr: str, *modules: str):
    """Import ``attr`` from the first module that provides it."""
    import importlib

    last = None
    for name in modules:
        try:
            return getattr(importlib.import_module(name), attr)
        except (ImportError, AttributeError) as exc:
            last = exc
    raise ImportError(
        f"cannot import {attr!r} from any of {', '.join(modules)}"
    ) from last


def _get(obj, *names: str, default=None):
    """First attribute of ``obj`` that exists (new name, then old name)."""
    for name in names:
        if hasattr(obj, name):
            return getattr(obj, name)
    return default


def _set(obj, names: tuple[str, ...], value) -> None:
    for name in names:
        if hasattr(obj, name):
            setattr(obj, name, value)
            return
    setattr(obj, names[0], value)


def _components(asm) -> list:
    return _get(asm, "components", "composants", default=[])


def _unread(obj) -> dict:
    return _get(obj, "unread", "non_lus", default={})


def _sheets(drawing) -> list:
    return _get(drawing, "sheets", "feuilles", default=[])


def _views(sheet) -> list:
    return _get(sheet, "views", "vues", default=[])


def _view_edges(view) -> list:
    return _get(view, "edges", "aretes", default=[])


def _normalise_view(view: dict) -> dict:
    """Give a to_view/maillage dict the keys the GUI reads, whichever
    naming generation produced it (vertices/radius/bodies vs
    sommets/rayon/corps). Original keys are kept."""
    view = dict(view)
    for new, old in (("vertices", "sommets"), ("radius", "rayon"),
                     ("bodies", "corps")):
        if old not in view and new in view:
            view[old] = view[new]
    faces = []
    for face in view.get("faces", []):
        face = dict(face)
        if "corps" not in face and "body" in face:
            face["corps"] = face["body"]
        if "nom" not in face and "name" in face:
            face["nom"] = face["name"]
        faces.append(face)
    view["faces"] = faces
    return view


def _ocp_state() -> tuple[bool, str | None, bool]:
    """(installed, version, compatible) for OpenCASCADE (OCP).

    OCP 8 (OCCT 8) renamed the collection typedefs OpenSW's
    tools/vue3d.py imports (``TDF_LabelSequence``,
    ``TopTools_IndexedMapOfShape`` moved to ``OCP.collections``) and
    changed ``Bnd_Box.Get()``, so an OCP 8 install breaks part 3D
    preview with ImportError even though ``import OCP`` succeeds.
    Compatible means the 7.x names vue3d/bridge rely on are present.
    """
    try:
        import OCP
    except ImportError:
        return False, None, False
    version = getattr(OCP, "__version__", None)
    if not version:
        try:
            from importlib.metadata import version as pkg_version

            for dist in ("cadquery-ocp", "cadquery-ocp-novtk"):
                try:
                    version = pkg_version(dist)
                    break
                except Exception:
                    continue
        except Exception:
            pass
    try:
        from OCP.TDF import TDF_LabelSequence  # noqa: F401
        from OCP.TopTools import TopTools_IndexedMapOfShape  # noqa: F401

        compatible = True
    except ImportError:
        compatible = False
    return True, version, compatible


def cmd_check(opensw: Path) -> dict:
    # Do not fail on a wrong OpenSW folder: the GUI still needs the
    # python/olefile/defusedxml/ocp state for its install buttons.
    info = {
        "ok": True,
        "python": sys.version.split()[0],
        "opensw": str(opensw),
        "opensw_ok": (opensw / "src" / "sldprt").is_dir(),
        "olefile": False,
        "olefile_version": None,
        "defusedxml": False,
        "defusedxml_version": None,
        "ocp": False,
        "ocp_version": None,
        "ocp_compatible": False,
    }

    def pkg_version(module, dist):
        version = getattr(module, "__version__", None)
        if version:
            return str(version)
        try:
            from importlib.metadata import version as dist_version

            return dist_version(dist)
        except Exception:
            return None

    try:
        import olefile

        info["olefile"] = True
        info["olefile_version"] = pkg_version(olefile, "olefile")
    except ImportError:
        pass
    try:
        import defusedxml

        info["defusedxml"] = True
        info["defusedxml_version"] = pkg_version(defusedxml, "defusedxml")
    except ImportError:
        pass
    installed, version, compatible = _ocp_state()
    info["ocp"] = installed
    info["ocp_version"] = version
    info["ocp_compatible"] = compatible
    return info


def _preview_images(
    path: Path,
) -> tuple[str | None, list[tuple[str | None, str | None]]]:
    """Stored preview images: (whole-file PNG, [(sheet name, PNG), ...]).

    A drawing keeps one preview image per sheet (``Images/Sheet_<n>``);
    a sheet SolidWorks kept no image of comes back with ``None``.
    The whole-file image falls back to the first sheet image, as before.
    """
    try:
        from sldprt import open_container
        from sldprt.properties import read_properties

        with quiet():
            info = read_properties(open_container(path))
        png = (
            info.get("apercu_grand_png") or info.get("large_preview_png")
            or info.get("preview_large_png") or info.get("apercu_png")
            or info.get("preview_png")
        )
        whole = base64.b64encode(png).decode("ascii") if png else None
        sheets = []
        for sheet in info.get("feuilles") or info.get("sheets") or []:
            sheet_png = sheet.get("png")
            sheets.append((
                sheet.get("name") or sheet.get("nom"),
                base64.b64encode(sheet_png).decode("ascii")
                if sheet_png else None,
            ))
        if whole is None:
            whole = next((img for _name, img in sheets if img), None)
        return whole, sheets
    except Exception:
        return None, []


def _preview_image(path: Path) -> str | None:
    """Base64 PNG preview stored in the file, if any (fallback view)."""
    return _preview_images(path)[0]


MAX_EDGE_SEGMENTS = 150_000


def _pack_segments(segments: list[tuple[float, ...]], source: str) -> dict:
    from array import array

    flat = array("f")
    for seg in segments[:MAX_EDGE_SEGMENTS]:
        flat.extend(seg)
    if sys.byteorder != "little":
        flat.byteswap()
    return {
        "segments": base64.b64encode(flat.tobytes()).decode("ascii"),
        "count": min(len(segments), MAX_EDGE_SEGMENTS),
        "source": source,
        "truncated": len(segments) > MAX_EDGE_SEGMENTS,
    }


def _mesh_boundary_edges(view: dict) -> dict:
    """Face-boundary segments derived from the triangle soup: an edge used
    by a single triangle of its face is on that face's boundary. Shared
    boundaries between two faces are de-duplicated."""
    from array import array

    pts = array("f")
    pts.frombytes(base64.b64decode(view["sommets"]))
    if sys.byteorder != "little":
        pts.byteswap()
    segments: dict[tuple, tuple[float, ...]] = {}
    tri = 0
    for face in view["faces"]:
        counts: dict[tuple, tuple[float, ...]] = {}
        for _ in range(face["triangles"]):
            verts = []
            for v in range(3):
                o = (tri * 3 + v) * 3
                verts.append((pts[o], pts[o + 1], pts[o + 2]))
            for a, b in ((0, 1), (1, 2), (2, 0)):
                pa, pb = verts[a], verts[b]
                ka = tuple(round(x, 4) for x in pa)
                kb = tuple(round(x, 4) for x in pb)
                if ka == kb:
                    continue
                key = (ka, kb) if ka < kb else (kb, ka)
                if key in counts:
                    counts[key] = None  # internal triangulation edge
                else:
                    counts[key] = (*pa, *pb)
            tri += 1
        for key, seg in counts.items():
            if seg is not None:
                segments.setdefault(key, seg)
    return _pack_segments(list(segments.values()), "mesh face boundaries")


def _exact_edges(step_path: Path, centre: list[float], rayon: float) -> dict:
    """Exact model edges from the STEP, discretised with OpenCASCADE.
    Coordinates are centred millimetres, the same frame as the mesh."""
    from OCP.BRepAdaptor import BRepAdaptor_Curve
    from OCP.GCPnts import GCPnts_QuasiUniformDeflection
    from OCP.IFSelect import IFSelect_ReturnStatus
    from OCP.STEPControl import STEPControl_Reader
    from OCP.TopAbs import TopAbs_EDGE
    from OCP.TopExp import TopExp
    from OCP.TopTools import TopTools_IndexedMapOfShape
    from OCP.TopoDS import TopoDS

    reader = STEPControl_Reader()
    if reader.ReadFile(str(step_path)) != IFSelect_ReturnStatus.IFSelect_RetDone:
        raise RuntimeError("OpenCASCADE cannot read the STEP for edges")
    reader.TransferRoots()
    shape = reader.OneShape()
    edge_map = TopTools_IndexedMapOfShape()
    TopExp.MapShapes_s(shape, TopAbs_EDGE, edge_map)
    deflection = max(rayon * 0.0015, 0.01)
    segments: list[tuple[float, ...]] = []
    for i in range(1, edge_map.Extent() + 1):
        edge = TopoDS.Edge_s(edge_map.FindKey(i))
        curve = BRepAdaptor_Curve(edge)
        discretiser = GCPnts_QuasiUniformDeflection(curve, deflection)
        if not discretiser.IsDone() or discretiser.NbPoints() < 2:
            continue
        points = []
        for k in range(1, discretiser.NbPoints() + 1):
            pnt = discretiser.Value(k)
            points.append((
                pnt.X() - centre[0],
                pnt.Y() - centre[1],
                pnt.Z() - centre[2],
            ))
        for a, b in zip(points, points[1:]):
            if a != b:
                segments.append((*a, *b))
        if len(segments) > MAX_EDGE_SEGMENTS:
            break
    if not segments:
        raise RuntimeError("no edges discretised from the STEP")
    return _pack_segments(segments, "exact edges (OpenCASCADE)")


_SW_YEAR_BY_STAMP = {
    1950: "2001Plus", 2500: "2004", 2800: "2005", 3100: "2006",
    3400: "2007", 3800: "2008", 4400: "2010", 6000: "2013",
    7000: "2014",
}


def _sw_year(stamp: int | None) -> str | None:
    """SolidWorks release for an _MO_VERSION stamp (last save).

    Stamps run in 1000 steps per year from 2014 (7000): a stamp in
    (7000, 8000] is 2015, 11000 is 2018, 19000 is 2026. Older stamps
    are irregular; only well-known exact values are mapped.
    """
    if not stamp:
        return None
    if stamp > 7000:
        return str(2014 + (stamp - 7001) // 1000 + 1)
    return _SW_YEAR_BY_STAMP.get(stamp)


def _file_version_info(opensw: Path, path: Path) -> dict:
    """Last-saved SolidWorks release + created/modified dates.

    The ``_MO_VERSION_<n>`` stream stamp records the release that
    last saved the file. ``docProps/core.xml`` carries the created
    and modified dates (UTC). The creating release lives in the
    History/Biography streams, whose layout is not decoded here, so
    it is not reported rather than guessed.
    """
    setup_paths(opensw)
    from sldprt import open_container

    container = open_container(path)
    stamp = None
    for blob in container.blobs:
        if "_MO_VERSION_" not in blob.name:
            continue
        digits = blob.name.split("_MO_VERSION_", 1)[1].split("/", 1)[0]
        if digits.isdigit():
            stamp = max(stamp or 0, int(digits))
    created = modified = None
    core = container.get("docProps/core.xml")
    if core is not None:
        import re

        text = bytes(core.data).decode("utf-8", "replace")
        # core.xml repeats created/modified groups per save; the
        # earliest created and latest modified are the meaningful pair.
        found = re.findall(r"<dcterms:created>([^<]+)</dcterms:created>", text)
        if found:
            created = min(found)
        found = re.findall(r"<dcterms:modified>([^<]+)</dcterms:modified>", text)
        if found:
            modified = max(found)
    return {
        "sw_stamp": stamp,
        "sw_last_saved": _sw_year(stamp),
        "created": created,
        "modified": modified,
    }


def cmd_preview(opensw: Path, path: Path, parts: list[Path]) -> dict:
    result = _cmd_preview(opensw, path, parts)
    try:
        result.update(_file_version_info(opensw, path))
    except Exception:
        pass  # version info is decoration; never fail the preview
    return result


def _cmd_preview(opensw: Path, path: Path, parts: list[Path]) -> dict:
    setup_paths(opensw)
    suffix = path.suffix.lower()

    if suffix == ".sldasm":
        from sldprt.assembly import read_assembly

        to_view = _import_first(
            "to_view", "sldprt.assembly_export", "sldprt.assembly"
        )
        with quiet():
            asm = read_assembly(path)
            view = _normalise_view(to_view(asm))
        components = [
            {
                "name": _get(c, "name", "nom"),
                "file": _get(c, "file", "fichier"),
                "hidden": bool(_get(c, "hidden", "cache", default=False)),
                "suppressed": bool(
                    _get(c, "suppressed", "supprime", default=False)
                ),
                "configuration": c.configuration,
            }
            for c in _components(asm)
        ]
        try:
            view["edges"] = _mesh_boundary_edges(view)
        except Exception as exc:
            view["edges"] = None
            view["edges_warning"] = f"edge derivation failed: {exc}"
        return {
            "ok": True,
            "kind": "mesh",
            "source": "assembly display mesh (not exact geometry)",
            "view": view,
            "components": components,
            "not_read": _unread(asm),
        }

    if suffix == ".sldprt":
        # Exact solid -> STEP (OpenSW) -> triangle mesh (OpenCASCADE via
        # the project's own tools/vue3d.py). Without OCP there is no mesh,
        # so fall back to the stored preview image and say so.
        ocp_installed, ocp_version, ocp_compatible = _ocp_state()
        if not ocp_compatible:
            # No OCP, or OCP 8 whose renamed collections break
            # tools/vue3d.py: show the stored preview image instead
            # of failing the whole load. Export is unaffected.
            if ocp_installed:
                warning = (
                    f"OpenCASCADE (OCP {ocp_version or '8'}) is too new "
                    "for OpenSW part preview; install "
                    '"cadquery-ocp-novtk>=7.9,<8" instead. '
                    "Showing the preview image stored in the file."
                )
            else:
                warning = (
                    "3D preview needs OpenCASCADE: "
                    'pip install "cadquery-ocp-novtk>=7.9,<8". '
                    "Showing the preview image stored in the file instead."
                )
            return {
                "ok": True,
                "kind": "image",
                "source": "stored preview image",
                "png_base64": _preview_image(path),
                "warning": warning,
            }
        import vue3d
        import convert

        with tempfile.TemporaryDirectory(prefix="opensw-gui-") as tmp:
            step_path = Path(tmp) / (path.stem + ".STEP")
            with quiet():
                try:
                    told = convert.step(path, step_path)
                except Exception as exc:
                    if "no Parasolid partition" not in str(exc):
                        raise
                    # No Config-*-Partition stream: the file stores no
                    # B-rep geometry (empty/sketch-only part, all
                    # features suppressed, configuration geometry not
                    # saved, or a format variant OpenSW cannot read).
                    # A surface-only part still has a partition, so
                    # this is not the surface-body case. Show the
                    # stored preview image; export will fail likewise.
                    return {
                        "ok": True,
                        "kind": "image",
                        "source": "stored preview image",
                        "png_base64": _preview_image(path),
                        "warning": (
                            "No Parasolid partition in this file: no "
                            "stored B-rep geometry. Showing the preview "
                            "image stored in the file; STEP/Parasolid "
                            "export will fail the same way."
                        ),
                    }
                view = _normalise_view(vue3d.maillage(step_path))
                try:
                    view["edges"] = _exact_edges(
                        step_path, view["centre"], view["rayon"]
                    )
                except Exception as exc:
                    view["edges"] = _mesh_boundary_edges(view)
                    view["edges_warning"] = (
                        f"exact edges unavailable ({exc}); "
                        "using mesh face boundaries"
                    )
        return {
            "ok": True,
            "kind": "mesh",
            "source": f"exact solid via STEP + OpenCASCADE ({told})",
            "view": view,
        }

    if suffix == ".slddrw":
        from sldprt.drawing import read_drawing

        with quiet():
            drawing = read_drawing(path)
        whole_png, sheet_images = _preview_images(path)
        # Match each sheet's stored image by name (the properties list
        # need not be in drawing order), falling back to position.
        image_by_name = {}
        for sheet_name, sheet_png in sheet_images:
            if sheet_name and sheet_name not in image_by_name:
                image_by_name[sheet_name] = sheet_png
        return {
            "ok": True,
            "kind": "image",
            "source": "sheet preview image stored in the file",
            "png_base64": whole_png,
            "sheets": [
                {
                    "name": _get(f, "name", "nom"),
                    "active": bool(f.active),
                    "elements": len(f.elements),
                    "png_base64": image_by_name.get(
                        _get(f, "name", "nom"),
                        sheet_images[i][1] if i < len(sheet_images) else None,
                    ),
                    "views": [
                        {
                            "name": _get(v, "name", "nom"),
                            "mode": v.mode,
                            "with_edges": bool(
                                _get(v, "with_edges", "avec_aretes",
                                     default=True)
                            ),
                            "edges": len(_view_edges(v)),
                            "shaded_faces": len(
                                _get(v, "shading", "ombrage", default=[])
                            ),
                        }
                        for v in _views(f)
                    ],
                }
                for i, f in enumerate(_sheets(drawing))
            ],
            "not_read": _unread(drawing),
            "warning": "Drawings are 2D: export DXF/SVG for the vector sheet.",
        }

    raise ValueError(f"Unsupported file type: {path.name}")


def _comp_file(c) -> str:
    return _get(c, "file", "fichier", default="") or ""


def _comp_suppressed(c) -> bool:
    return bool(_get(c, "suppressed", "supprime", default=False))


def _comp_hidden(c) -> bool:
    return bool(_get(c, "hidden", "cache", default=False))


def _sw_paths(input_path: Path) -> dict[str, list[Path]]:
    """Original reference paths (swFile/@swPath) stored in the assembly,
    by lower-cased file name. Best effort: any failure means no paths."""
    try:
        from sldprt import open_container

        container = open_container(input_path)
        blob = container.get("swXmlContents/COMPINSTANCETREE")
        if blob is None:
            return {}
        root = ET.fromstring(blob.data)
    except Exception:
        return {}
    paths: dict[str, list[Path]] = {}
    for elem in root.iter():
        if not elem.tag.rsplit("}", 1)[-1] == "swFile":
            continue
        raw = (elem.get("swPath") or "").strip()
        if not raw:
            continue
        base = raw.replace("\\", "/").rsplit("/", 1)[-1]
        if base:
            paths.setdefault(base.lower(), []).append(Path(raw))
    return paths


def _pick(candidates: list[Path]) -> tuple[Path | None, bool]:
    """One usable file from same-name candidates.

    Returns (path, conflict). Identical copies (same size and hash) are
    fine and one is used; same name with different content is a conflict
    and nothing is chosen silently."""
    usable: list[Path] = []
    seen: set[str] = set()
    for p in candidates:
        try:
            if not p.is_file():
                continue
        except OSError:
            continue
        key = os.path.normcase(os.path.abspath(str(p)))
        if key not in seen:
            seen.add(key)
            usable.append(p)
    if not usable:
        return None, False
    usable.sort(key=lambda p: str(p).lower())
    if len(usable) == 1:
        return usable[0], False
    try:
        sizes = {p.stat().st_size for p in usable}
        if len(sizes) > 1:
            return None, True
        digests = set()
        for p in usable:
            h = hashlib.sha256()
            with p.open("rb") as fh:
                for chunk in iter(lambda: fh.read(1024 * 1024), b""):
                    h.update(chunk)
            digests.add(h.hexdigest())
    except OSError:
        return None, True
    if len(digests) == 1:
        return usable[0], False
    return None, True


def _find_parts(
    asm, input_path: Path, extra_parts: list[Path]
) -> tuple[dict[str, Path], dict[str, str], list[str]]:
    """Part files for an exact assembly STEP, searched in order:
    explicitly multi-selected files, the SolidWorks original reference
    paths (swPath, only when the file still exists there), the
    assembly's own folder, then recursive subfolders. File-name match
    is case-insensitive. Returns (found, source per part, conflicts)."""
    wanted = {
        _comp_file(c).lower(): _comp_file(c)
        for c in _components(asm)
        if _comp_file(c) and not _comp_suppressed(c) and not _comp_hidden(c)
    }
    found: dict[str, Path] = {}
    sources: dict[str, str] = {}
    conflicted: set[str] = set()

    def offer(label: str, by_lower: dict[str, list[Path]]) -> None:
        for lower, name in wanted.items():
            if name in found or lower not in by_lower:
                continue
            path, conflict = _pick(by_lower[lower])
            if path is not None:
                found[name] = path
                sources[name] = label
                conflicted.discard(name)
            elif conflict:
                conflicted.add(name)

    extra: dict[str, list[Path]] = {}
    for p in extra_parts:
        extra.setdefault(p.name.lower(), []).append(p)
    offer("多選", extra)

    offer("原始路徑", _sw_paths(input_path))

    folder = input_path.parent
    if folder.is_dir():
        same: dict[str, list[Path]] = {}
        try:
            for p in folder.iterdir():
                if p.is_file():
                    same.setdefault(p.name.lower(), []).append(p)
        except OSError:
            same = {}
        offer("同資料夾", same)

    if len(found) < len(wanted) and folder.is_dir():
        sub: dict[str, list[Path]] = {}
        for dirpath, dirnames, filenames in os.walk(folder):
            dirnames.sort(key=str.lower)
            if Path(dirpath) == folder:
                continue  # own folder already searched above
            for filename in filenames:
                lower = filename.lower()
                if lower in wanted and lower.endswith(".sldprt"):
                    sub.setdefault(lower, []).append(Path(dirpath) / filename)
        offer("子資料夾", sub)

    conflicts = sorted(conflicted - set(found), key=str.lower)
    return found, sources, conflicts


def _step_report(
    asm,
    found: dict[str, Path],
    sources: dict[str, str],
    conflicts: list[str],
    unreadable: dict[str, str],
    report,
) -> tuple[list[str], int]:
    """Full STEP accounting lines for the GUI log, plus the number of
    instances that could not be written (missing + unreadable +
    refused). Suppressed/hidden are normal skips, not incompleteness.
    ``report`` is the upstream AssemblyReport, or None when the export
    failed before one was returned."""
    comps = _components(asm)
    suppressed = [c for c in comps if _comp_suppressed(c)]
    hidden = [c for c in comps if not _comp_suppressed(c) and _comp_hidden(c)]
    visible = [
        c for c in comps if not _comp_suppressed(c) and not _comp_hidden(c)
    ]

    def types_of(items) -> int:
        return len({_comp_file(c).lower() for c in items if _comp_file(c)})

    visible_counts: dict[str, int] = {}
    for c in visible:
        lower = _comp_file(c).lower()
        visible_counts[lower] = visible_counts.get(lower, 0) + 1

    def inst_of(names) -> int:
        return sum(visible_counts.get(n.lower(), 0) for n in names)

    if report is not None:
        written_inst = int(getattr(report, "instances", 0) or 0)
        written_types = len(getattr(report, "parts", {}) or {})
        # The writer counts unreadable parts as missing; split them out
        # so each instance lands in exactly one category.
        missing = {
            n: k
            for n, k in (getattr(report, "missing", {}) or {}).items()
            if n.lower() not in {u.lower() for u in unreadable}
        }
        refused = dict(getattr(report, "refused", {}) or {})
    else:
        written_inst = 0
        written_types = 0
        missing = {
            _comp_file(c): visible_counts[_comp_file(c).lower()]
            for c in visible
            if _comp_file(c) not in found
            and _comp_file(c).lower()
            not in {u.lower() for u in unreadable}
        }
        # Found and readable, yet the export still failed: no solid
        # could be written from them.
        refused = {
            name: "no solid body could be written"
            for name in found
            if name not in unreadable
        }

    missing_inst = sum(missing.values())
    unreadable_inst = inst_of(unreadable)
    refused_inst = inst_of(refused)
    incomplete = missing_inst + unreadable_inst + refused_inst

    lines = [
        f"STEP 報告: 組件共 {len(comps)} 個實例 / {types_of(comps)} 種零件",
        f"  寫入: {written_inst} 個實例 / {written_types} 種零件",
    ]
    if suppressed:
        lines.append(
            f"  抑制略過: {len(suppressed)} 個實例 / {types_of(suppressed)} 種零件"
        )
    if hidden:
        lines.append(
            f"  隱藏略過: {len(hidden)} 個實例 / {types_of(hidden)} 種零件"
        )
    if missing:
        detail = ", ".join(
            f"{n} x{k}" for n, k in sorted(missing.items(), key=lambda kv: kv[0].lower())
        )
        lines.append(
            f"  缺少零件檔: {missing_inst} 個實例 / {len(missing)} 種零件 ({detail})"
        )
    if unreadable:
        detail = "; ".join(
            f"{n} x{visible_counts.get(n.lower(), 0)}: {msg[:120]}"
            for n, msg in sorted(unreadable.items(), key=lambda kv: kv[0].lower())
        )
        lines.append(
            f"  無法讀取零件檔: {unreadable_inst} 個實例 / "
            f"{len(unreadable)} 種零件 ({detail})"
        )
    if refused:
        detail = "; ".join(
            f"{n} x{visible_counts.get(n.lower(), 0)}: {reason}"
            for n, reason in sorted(refused.items(), key=lambda kv: kv[0].lower())
        )
        lines.append(
            f"  無實體可寫: {refused_inst} 個實例 / {len(refused)} 種零件 ({detail})"
        )
    source_counts = {
        label: sum(1 for s in sources.values() if s == label)
        for label in ("多選", "原始路徑", "同資料夾", "子資料夾")
    }
    source_line = "  零件來源: " + " / ".join(
        f"{label} {count}" for label, count in source_counts.items()
    ) + " 種零件"
    if conflicts:
        source_line += "; 同名衝突未採用: " + ", ".join(conflicts)
    lines.append(source_line)
    if incomplete:
        lines.append(
            f"  結論: 不完整，缺少/未能寫入 {incomplete} 個實例"
            "（抑制/隱藏屬正常略過）。"
            "可將組立與全部子零組件扁平化合併至單一資料夾後再嘗試轉檔。"
        )
    else:
        lines.append("  結論: 完整（抑制/隱藏屬正常略過）。")
    return lines, incomplete


def cmd_export(
    opensw: Path, path: Path, fmt: str, out: Path, parts: list[Path]
) -> dict:
    setup_paths(opensw)
    suffix = path.suffix.lower()
    out.parent.mkdir(parents=True, exist_ok=True)
    detail = ""
    extra: dict = {}

    if suffix == ".sldprt":
        import convert

        if fmt == "step":
            with quiet():
                detail = convert.step(path, out)
        elif fmt == "parasolid":
            with quiet():
                detail = convert.parasolid(path, out)
        elif fmt == "sketches-step":
            from sldprt import sketch_view

            with quiet():
                reading = sketch_view.read(path)
                sketch_view.write_step(reading, out, f"{path.stem} - sketches")
            detail = "sketch curves only, no solid"
        else:
            raise ValueError(f"Format {fmt} is not available for .SLDPRT")

    elif suffix == ".sldasm":
        from sldprt.assembly import read_assembly

        to_stl = _import_first(
            "to_stl", "sldprt.assembly_export", "sldprt.assembly"
        )
        with quiet():
            asm = read_assembly(path)
        if fmt == "stl":
            with quiet():
                out.write_bytes(to_stl(asm))
            detail = "display mesh, mm (not exact geometry)"
        elif fmt == "bom-csv":
            counts: dict[str, dict] = {}
            for c in _components(asm):
                if _get(c, "suppressed", "supprime", default=False) or _get(
                    c, "exclude_from_bom", "hors_nomenclature", default=False
                ):
                    continue
                fichier = _get(c, "file", "fichier")
                row = counts.setdefault(
                    fichier,
                    {"file": fichier, "configuration": c.configuration,
                     "qty": 0},
                )
                row["qty"] += 1
            with out.open("w", newline="", encoding="utf-8-sig") as fh:
                writer = csv.DictWriter(fh, fieldnames=["file", "configuration", "qty"])
                writer.writeheader()
                writer.writerows(sorted(counts.values(), key=lambda r: r["file"].lower()))
            detail = f"{len(counts)} distinct part files"
        elif fmt == "step":
            from sldprt.load import load_model
            from sldprt.step_assembly import write_step_assembly

            found, sources, conflicts = _find_parts(asm, path, parts)
            models, unreadable = {}, {}
            with quiet():
                for name, part_path in found.items():
                    try:
                        models[name] = load_model(part_path)
                    except Exception as exc:  # keep going, report at the end
                        unreadable[name] = f"{type(exc).__name__}: {exc}"
                try:
                    report = write_step_assembly(asm, models, out, name=out.stem)
                except Exception as exc:
                    lines, _ = _step_report(
                        asm, found, sources, conflicts, unreadable, None
                    )
                    raise BridgeError(
                        f"{type(exc).__name__}: {exc}", lines
                    ) from exc
            detail = (
                f"exact STEP, {report.instances} instance(s) of "
                f"{len(report.parts)} part(s)"
            )
            lines, incomplete = _step_report(
                asm, found, sources, conflicts, unreadable, report
            )
            extra = {
                "report_lines": lines,
                "incomplete_instances": incomplete,
            }
        else:
            raise ValueError(f"Format {fmt} is not available for .SLDASM")

    elif suffix == ".slddrw":
        from sldprt import drawing as drawing_mod
        from sldprt.drawing import read_drawing

        to_dxf = _import_first(
            "to_dxf", "sldprt.drawing_export", "sldprt.drawing"
        )
        to_svg = _import_first(
            "to_svg", "sldprt.drawing_export", "sldprt.drawing"
        )

        def edge_count(d) -> int:
            return sum(
                len(_view_edges(v)) for f in _sheets(d) for v in _views(f)
            )

        with quiet():
            drawing = read_drawing(path)
        notes = []
        if edge_count(drawing) == 0 and hasattr(drawing_mod, "_cacher"):
            # The hidden-edge filter (_cacher, older OpenSW only) can
            # remove every edge of a section view, whose edges lie in
            # the cutting plane. Retry with it disabled (monkeypatch
            # only; project files untouched).
            original = drawing_mod._cacher
            drawing_mod._cacher = lambda *a, **k: None
            try:
                with quiet():
                    retry = read_drawing(path)
            finally:
                drawing_mod._cacher = original
            if edge_count(retry) > 0:
                drawing = retry
                notes.append(
                    "model edges recovered by disabling the hidden-edge "
                    "filter (hidden edges may be included)"
                )
        # A shaded view may store "edges off"; DXF writes them anyway, so
        # make SVG do the same instead of silently dropping model edges.
        forced = 0
        for f in _sheets(drawing):
            for v in _views(f):
                if _view_edges(v) and not _get(
                    v, "with_edges", "avec_aretes", default=True
                ):
                    _set(v, ("with_edges", "avec_aretes"), True)
                    forced += 1
        if forced:
            notes.append(f"edges forced on for {forced} shaded view(s)")
        total_edges = edge_count(drawing)
        view_info = "; ".join(
            f"{_get(v, 'name', 'nom')}: mode={v.mode}, "
            f"edges={len(_view_edges(v))}"
            for f in _sheets(drawing) for v in _views(f)
        ) or "no model views"
        with quiet():
            if fmt == "dxf":
                rendered = [
                    (_get(f, "name", "nom"), to_dxf(f).encode("cp1252"))
                    for f in _sheets(drawing)
                ]
                ext = "dxf"
            elif fmt == "svg":
                rendered = [
                    (_get(f, "name", "nom"), to_svg(f).encode("utf-8"))
                    for f in _sheets(drawing)
                ]
                ext = "svg"
            else:
                raise ValueError(f"Format {fmt} is not available for .SLDDRW")
        if len(rendered) == 1:
            out.write_bytes(rendered[0][1])
            detail = f"1 sheet ({rendered[0][0]})"
        else:
            with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zf:
                for i, (name, data) in enumerate(rendered, start=1):
                    safe = "".join(ch if ch.isalnum() or ch in " -_" else "_" for ch in name)
                    zf.writestr(f"{path.stem}-{i:02d}-{safe.strip() or i}.{ext}", data)
            detail = f"{len(rendered)} sheets, zipped"
        detail += f"; model edges: {total_edges} ({view_info})"
        if notes:
            detail += "; " + "; ".join(notes)
        if _unread(drawing):
            detail += "; not read: " + ", ".join(
                f"{k} x{v}" for k, v in _unread(drawing).items()
            )
        if total_edges == 0:
            detail += (
                "; WARNING: no model edges were read from this drawing, "
                "the export holds annotations only"
            )

    else:
        raise ValueError(f"Unsupported file type: {path.name}")

    if not out.exists() or out.stat().st_size == 0:
        raise RuntimeError(f"Export produced no file: {out}")
    return {
        "ok": True,
        "out": str(out),
        "bytes": out.stat().st_size,
        "detail": detail,
        **extra,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("check", "preview", "export"):
        p = sub.add_parser(name)
        p.add_argument("--opensw", type=Path, required=True)
        if name != "check":
            p.add_argument("--input", type=Path, required=True)
            p.add_argument("--parts", type=Path, nargs="*", default=[])
        if name == "export":
            p.add_argument("--format", required=True)
            p.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()

    try:
        if args.command == "check":
            emit(cmd_check(args.opensw))
        elif args.command == "preview":
            emit(cmd_preview(args.opensw, args.input, args.parts))
        else:
            emit(cmd_export(args.opensw, args.input, args.format, args.out, args.parts))
        return 0
    except Exception as exc:
        payload = {
            "ok": False,
            "error": (
                str(exc)
                if isinstance(exc, BridgeError)
                else f"{type(exc).__name__}: {exc}"
            ),
            "trace": traceback.format_exc(limit=3),
        }
        if isinstance(exc, BridgeError) and exc.report_lines:
            payload["report_lines"] = exc.report_lines
        emit(payload)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
