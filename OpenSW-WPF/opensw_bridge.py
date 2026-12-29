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
import io
import json
import sys
import tempfile
import traceback
import zipfile
from pathlib import Path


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


def cmd_check(opensw: Path) -> dict:
    # Do not fail on a wrong OpenSW folder: the GUI still needs the
    # python/olefile/ocp state to enable or grey out its install buttons.
    info = {
        "ok": True,
        "python": sys.version.split()[0],
        "opensw": str(opensw),
        "opensw_ok": (opensw / "src" / "sldprt").is_dir(),
        "olefile": False,
        "ocp": False,
    }
    try:
        import olefile  # noqa: F401

        info["olefile"] = True
    except ImportError:
        pass
    try:
        import OCP  # noqa: F401

        info["ocp"] = True
    except ImportError:
        pass
    return info


def _preview_image(path: Path) -> str | None:
    """Base64 PNG preview stored in the file, if any (fallback view)."""
    try:
        from sldprt import open_container
        from sldprt.properties import read_properties

        with quiet():
            info = read_properties(open_container(path))
        png = info.get("apercu_grand_png") or info.get("apercu_png")
        if png:
            return base64.b64encode(png).decode("ascii")
        sheets = info.get("feuilles") or []
        for sheet in sheets:
            if sheet.get("png"):
                return base64.b64encode(sheet["png"]).decode("ascii")
    except Exception:
        pass
    return None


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


def cmd_preview(opensw: Path, path: Path, parts: list[Path]) -> dict:
    setup_paths(opensw)
    suffix = path.suffix.lower()

    if suffix == ".sldasm":
        from sldprt.assembly import read_assembly, to_view

        with quiet():
            asm = read_assembly(path)
            view = to_view(asm)
        components = [
            {
                "name": c.nom,
                "file": c.fichier,
                "hidden": bool(c.cache),
                "suppressed": bool(c.supprime),
                "configuration": c.configuration,
            }
            for c in asm.composants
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
            "not_read": asm.non_lus,
        }

    if suffix == ".sldprt":
        # Exact solid -> STEP (OpenSW) -> triangle mesh (OpenCASCADE via
        # the project's own tools/vue3d.py). Without OCP there is no mesh,
        # so fall back to the stored preview image and say so.
        try:
            import OCP  # noqa: F401
            import vue3d
        except ImportError:
            return {
                "ok": True,
                "kind": "image",
                "source": "stored preview image",
                "png_base64": _preview_image(path),
                "warning": (
                    "3D preview needs OpenCASCADE: "
                    'pip install -e ".[occ]" inside the OpenSW folder. '
                    "Showing the preview image stored in the file instead."
                ),
            }
        import convert

        with tempfile.TemporaryDirectory(prefix="opensw-gui-") as tmp:
            step_path = Path(tmp) / (path.stem + ".STEP")
            with quiet():
                told = convert.step(path, step_path)
                view = vue3d.maillage(step_path)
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
        return {
            "ok": True,
            "kind": "image",
            "source": "sheet preview image stored in the file",
            "png_base64": _preview_image(path),
            "sheets": [
                {
                    "name": f.nom,
                    "active": bool(f.active),
                    "elements": len(f.elements),
                    "views": [
                        {
                            "name": v.nom,
                            "mode": v.mode,
                            "with_edges": bool(v.avec_aretes),
                            "edges": len(v.aretes),
                            "shaded_faces": len(v.ombrage),
                        }
                        for v in f.vues
                    ],
                }
                for f in drawing.feuilles
            ],
            "not_read": drawing.non_lus,
            "warning": "Drawings are 2D: export DXF/SVG for the vector sheet.",
        }

    raise ValueError(f"Unsupported file type: {path.name}")


def _find_parts(asm, input_path: Path, extra_parts: list[Path]) -> dict[str, Path]:
    """Part files for an exact assembly STEP: explicitly given files first,
    then the assembly's own folder (case-insensitive file-name match)."""
    wanted = {c.fichier.lower(): c.fichier for c in asm.composants if not c.supprime}
    found: dict[str, Path] = {}
    for p in extra_parts:
        if p.name.lower() in wanted:
            found[wanted[p.name.lower()]] = p
    folder = input_path.parent
    if folder.is_dir():
        by_lower = {p.name.lower(): p for p in folder.iterdir() if p.is_file()}
        for lower, name in wanted.items():
            if name not in found and lower in by_lower:
                found[name] = by_lower[lower]
    return found


def cmd_export(
    opensw: Path, path: Path, fmt: str, out: Path, parts: list[Path]
) -> dict:
    setup_paths(opensw)
    suffix = path.suffix.lower()
    out.parent.mkdir(parents=True, exist_ok=True)
    detail = ""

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
        from sldprt.assembly import read_assembly, to_stl

        with quiet():
            asm = read_assembly(path)
        if fmt == "stl":
            with quiet():
                out.write_bytes(to_stl(asm))
            detail = "display mesh, mm (not exact geometry)"
        elif fmt == "bom-csv":
            counts: dict[str, dict] = {}
            for c in asm.composants:
                if c.supprime or c.hors_nomenclature:
                    continue
                row = counts.setdefault(
                    c.fichier,
                    {"file": c.fichier, "configuration": c.configuration, "qty": 0},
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

            found = _find_parts(asm, path, parts)
            models, unreadable = {}, []
            with quiet():
                for name, part_path in found.items():
                    try:
                        models[name] = load_model(part_path)
                    except Exception as exc:  # keep going, report at the end
                        unreadable.append(f"{name}: {exc}")
                report = write_step_assembly(asm, models, out, name=out.stem)
            detail = (
                f"exact STEP, {report.instances} instance(s) of "
                f"{len(report.parts)} part(s)"
            )
            if report.missing:
                detail += "; missing parts left out: " + ", ".join(
                    f"{n} x{k}" for n, k in report.missing.items()
                )
            if unreadable:
                detail += "; unreadable: " + "; ".join(unreadable)
        else:
            raise ValueError(f"Format {fmt} is not available for .SLDASM")

    elif suffix == ".slddrw":
        from sldprt import drawing as drawing_mod
        from sldprt.drawing import read_drawing, to_dxf, to_svg

        def edge_count(d) -> int:
            return sum(len(v.aretes) for f in d.feuilles for v in f.vues)

        with quiet():
            drawing = read_drawing(path)
        notes = []
        if edge_count(drawing) == 0:
            # The hidden-edge filter (_cacher) can remove every edge of a
            # section view, whose edges lie in the cutting plane. Retry
            # with it disabled (monkeypatch only; project files untouched).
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
        for f in drawing.feuilles:
            for v in f.vues:
                if v.aretes and not v.avec_aretes:
                    v.avec_aretes = True
                    forced += 1
        if forced:
            notes.append(f"edges forced on for {forced} shaded view(s)")
        total_edges = edge_count(drawing)
        view_info = "; ".join(
            f"{v.nom}: mode={v.mode}, edges={len(v.aretes)}"
            for f in drawing.feuilles for v in f.vues
        ) or "no model views"
        with quiet():
            if fmt == "dxf":
                rendered = [
                    (f.nom, to_dxf(f).encode("cp1252")) for f in drawing.feuilles
                ]
                ext = "dxf"
            elif fmt == "svg":
                rendered = [
                    (f.nom, to_svg(f).encode("utf-8")) for f in drawing.feuilles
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
        if drawing.non_lus:
            detail += "; not read: " + ", ".join(
                f"{k} x{v}" for k, v in drawing.non_lus.items()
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
        emit(
            {
                "ok": False,
                "error": f"{type(exc).__name__}: {exc}",
                "trace": traceback.format_exc(limit=3),
            }
        )
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
