<p align="center">
  <a href="README.md">English</a> ·
  <a href="README.zh-TW.md">繁體中文</a> 
</p>

# openSW [![CodeQL](https://github.com/cehaho/OpenSW/actions/workflows/github-code-scanning/codeql/badge.svg)](https://github.com/cehaho/OpenSW/actions/workflows/github-code-scanning/codeql)

無需安裝 SolidWorks，即可將 SolidWorks 零件檔案（`.SLDPRT`）轉換為 Parasolid（`.x_t`）與 STEP 格式。也可以在網頁中檢視零件、組合件（`.SLDASM`）及工程圖（`.SLDDRW`）。

**線上試用：** 檔案不會上傳到任何伺服器，而是直接在瀏覽器中讀取及轉換。

網頁展示的三個範例：

**零件**：NIST PMI 測試模型 FTC 08，顯示對應特徵上的 DimXpert PMI，以及檔案屬性。

![含 DimXpert PMI 的 NIST 零件](docs/screenshots/part.png)

**組合件**：NIST MTC CRADA 盒體，從組合件儲存的顯示網格呈現 36 個元件，以及其物料清單。

![NIST 組合件及其物料清單](docs/screenshots/assembly.png)

**工程圖**：一塊 2×4 LEGO 積木，包含視圖、尺寸、標題欄及著色視圖，並顯示圖紙上的連結文字。

![LEGO 積木工程圖](docs/screenshots/drawing.png)

## 可讀取與無法讀取的內容

openSW 顯示 SolidWorks 儲存在檔案中的內容，不會重新計算任何資料：不會重新產生模型、不會重新建立鑲嵌網格，也不會從幾何形狀計算質量。它是用於互通性的檔案讀取工具，而不是 CAD 幾何核心或 API。

| 類型 | 可讀取 | 無法讀取 |
|---|---|---|
| **零件** | 零件儲存時所用組態的精確實體（Parasolid B-rep → `.x_t`、STEP）、顏色、面名稱 | 特徵樹（特徵、方程式、建模歷程）：取得的是最終實體，而不是其建構過程 |
| | 位於模型中正確位置的草圖：可在 3D 檢視中顯示，並僅將草圖曲線匯出為 STEP | 草圖尺寸與幾何關係；較舊儲存版本中的草圖 |
| | DimXpert PMI：尺寸及其公差、幾何公差、基準與基準參考框架，以及其所套用特徵的標稱幾何；在 3D 檢視中顯示於各特徵位置 | 尺寸的標稱值（SolidWorks 不會寫入，而是從幾何量測）；SolidWorks 在畫面上放置註記的位置；儲存時沒有幾何資訊之特徵（如圓角）上的註記；非 DimXpert 建立的 PMI |
| | 屬性：摘要、自訂與各組態屬性、組態名稱、材料與密度、預覽圖片 | 未隨組態儲存的幾何資料（網頁會指出哪些組態有儲存） |
| | **當 SolidWorks 有儲存時**的質量、體積、面積、質心及相對於質心的慣性資料（屬性連結到這些數值時會儲存） | SolidWorks 未儲存的質量特性 |
| **組合件** | 元件及依零件檔案彙整的物料清單（→ CSV）、元件位置、隱藏、抑制與排除於 BOM 的狀態、各實例顯示的組態；提供零件檔案時，CSV 也包含各零件的屬性與材料；配合關係（名稱、類型、連結的元件、距離值）、顯示網格（→ STL）；提供零件檔案時，還可取得精確的 STEP 組合件，以及依實例定位的零件草圖與 DimXpert PMI | 角度配合值與配合所參照的面；組態；精確幾何（儲存在零件檔案中） |
| **工程圖** | 圖紙、線段（含線型）、圓弧、文字（字型、顏色）、表格、圖片、模型視圖邊線（投影、局部、斷裂、裁剪及隱藏線移除視圖）、由 SolidWorks 儲存的顯示網格產生的著色視圖、圖面上的尺寸與公差（→ SVG、DXF）；連結文字（`$PRP:"…"`）及其顯示值；數值形式的尺寸（長度、半徑、直徑、角度）及長度公差；SolidWorks 儲存的各圖紙影像 | 尺寸所量測的邊線；除文字以外無法判斷徑向尺寸為 R 或 Ø；角度公差；剖面線、中心標記、圖紙格式；組合件中零件的位置（儲存在組合件檔案中） |

未能讀取的項目會記錄在日誌中，而不會被隱藏。

## 安裝

```sh
git clone https://github.com/cehaho/OpenSW
cd OpenSW
pip install -e ".[occ]"
```

需要 Python 3.10 或更新版本。`occ` 額外依賴項（OpenCASCADE）僅供網頁應用程式的 3D 檢視使用。

## 轉換

```sh
python tools/convert.py part.SLDPRT -o out/  # 輸出 .x_t 與 .STEP
python tools/convert.py --help
```

## 網頁應用程式

```sh
python tools/webui.py  # http://127.0.0.1:8765
```

拖入零件檔案，即可下載 `.x_t` 或 STEP，並在 3D 中檢視。按一下某個面可讀取其名稱 `F`；檢視方塊可將模型轉至標準視角。

「Sketches」開關可在零件上疊加顯示草圖，也可另外下載只有草圖、不含實體的 STEP。 「PMI」開關則顯示 DimXpert 註記，每項註記都以引線連至對應特徵。

網頁支援六種使用人數最多的語言：英文、中文、印地文、西班牙文、法文與阿拉伯文。

在此模式下，檔案會傳送至本機伺服器；上傳的檔案在轉換後刪除，結果則在 30 分鐘後刪除。可使用 `PORT` 與 `OPENSW_HOST` 設定位址；若部署於公開伺服器，應在前方設定具身分驗證功能的反向代理伺服器。

## 完全在瀏覽器中執行，無需伺服器

這就是發佈於線上頁面的版本。若要自行建置：

```sh
python tools/pages.py  # 產生 _site/
```

`_site/` 是同一個網頁，可由任何靜態網站主機（例如 GitHub Pages）提供服務。轉換器透過 [Pyodide](https://pyodide.org) 在瀏覽器中執行，3D 檢視則使用 [occt-import-js](https://github.com/kovacsv/occt-import-js)（WebAssembly 版 OpenCASCADE）。

檔案完全不會離開瀏覽器：不會上傳任何檔案，只會下載網頁及其程式庫。

產生的 STEP 與桌面版相同，差異僅在最後幾位數字（WebAssembly 的 `sin`／`cos`）以及 LF 換行符號。

## 在 FreeCAD 中使用

`freecad/` 是適用於 [FreeCAD](https://www.freecad.org) 1.0 或更新版本的匯入模組，可透過 **File > Open（檔案 > 開啟）** 開啟 SolidWorks 零件、組合件與工程圖。

```sh
python tools/freecad_addon.py  # 產生 _freecad/OpenSW/
```

將 `_freecad/OpenSW/` 複製到 FreeCAD 的 `Mod` 目錄，然後重新啟動 FreeCAD。

零件會以精確實體匯入，每個實體各自成為一個物件，並包含草圖（真正的 Sketcher 草圖，但沒有約束）。若零件檔案與組合件放在同一目錄，則可精確匯入組合件，且各實例使用各自的組態；否則使用顯示網格。工程圖則以平面幾何匯入。

詳細預期結果請參閱 [`freecad/README.md`](freecad/README.md)。

## 組合件

網頁應用程式使用 SolidWorks 儲存在組合件（`.SLDASM`）中的顯示網格，以 3D 呈現元件、位置、隱藏與抑制狀態。這不是精確幾何，精確幾何仍保存在零件檔案中。

可下載為 STL（二進位格式、毫米單位、元件已定位）。檔案屬性會列出元件、依零件檔案統計的數量（不包含抑制及排除於 BOM 的元件），以及配合關係；元件清單可下載為 CSV。

若連同零件檔案一起拖入，CSV 的每一列還會包含零件檔案自身記錄的材料與自訂屬性（零件編號、描述、連結質量等），每個屬性名稱各占一欄，內容依零件原始記錄輸出。

```python
from sldprt.assembly import read_assembly
from sldprt.assembly_export import to_stl

asm = read_assembly("assembly.SLDASM")
open("assembly.stl", "wb").write(to_stl(asm))
```

將組合件與其零件檔案一起拖入（可一次選取多個檔案，或使用 ZIP），即可下載精確的 STEP 組合件：各零件依自身幾何只寫入一次，再依組合件記錄的位置放置每個實例。

子組合件會展平成單一層級；未提供的零件會被略過，並在日誌中列出名稱。與 SolidWorks 一樣，抑制及隱藏的元件不會納入。

在八個測試組合件中，每個實體的體積與質心都與 SolidWorks 匯出的 STEP 相同。

```python
from sldprt.load import load_model
from sldprt.step_assembly import write_step_assembly

parts = {name: load_model(name) for name in ("cube.SLDPRT", "cylinder.SLDPRT")}
report = write_step_assembly(read_assembly("assembly.SLDASM"), parts, "assembly.STEP")
print(report.instances, report.missing)
```

## 工程圖

網頁應用程式也可將 SolidWorks 工程圖（`.SLDDRW`）逐張圖紙顯示為 SVG，包括線段、圓弧、文字（字型、大小、粗體、顏色及 Ø ± ° 符號）、表格儲存格與模型視圖。按一下線條可讀取其名稱。

不會重新計算任何內容：線條直接取自 SolidWorks 寫入檔案的資料。

可下載毫米單位的 DXF R12（多張圖紙時，每張各一個 DXF 並封裝成 ZIP），也可將各張圖紙下載為 SVG。DXF 中的顏色會對應到最接近的標準 AutoCAD 顏色，實心箭頭則轉為外框。

```python
from sldprt.drawing import read_drawing
from sldprt.drawing_export import to_dxf, to_svg

drawing = read_drawing("plan.SLDDRW")
svg = to_svg(drawing.active)
open("plan.dxf", "w", encoding="cp1252").write(to_dxf(drawing.active))
```

也能讀取舊版 SolidWorks 的工程圖，包括尺寸。著色視圖會使用工程圖為每個零件儲存的顯示網格來繪製。

對於組合件視圖，工程圖本身不會記錄組合件中零件的放置位置：將工程圖連同組合件檔案一起拖入（多個檔案或 ZIP），即可呈現著色視圖；若只有工程圖，則顯示其邊線。

目前尚未顯示：中心標記與剖面線。

## 檔案屬性

對任何零件、組合件或工程圖，網頁應用程式都能顯示檔案自身記錄的屬性，直接依儲存內容讀取，不進行計算，包括：摘要（標題、作者、關鍵字等）、建立與儲存日期及執行者、自訂屬性（含連結屬性的運算式）；對零件而言，還包含各組態的屬性、材料、密度，以及是否儲存幾何資料。

質量、體積、質心及慣性資料僅在 SolidWorks 有寫入時才會顯示；自訂屬性連結到這些資料時，SolidWorks 會將其寫入。每個值都已使用專門建立的測試零件，與 SolidWorks API 讀回的結果核對。

檔案中保留的預覽圖片也會顯示；按一下可依原始儲存尺寸檢視 PNG 預覽圖及較大的 Windows 點陣圖。工程圖會保留每張曾顯示圖紙的影像，預覽會隨目前顯示的圖紙切換。

```python
from sldprt import open_container
from sldprt.properties import read_properties

info = read_properties(open_container("part.SLDPRT"))
print(info["summary"], [c["name"] for c in info["configurations"]])
```

這些屬性可能透露比你預期更多的資訊（例如檔案原本的儲存資料夾、儲存者），因此在分享零件前值得先檢查。

## 測試

```sh
python -m unittest discover -s tests  # 讀取器測試
python tests/run_in_freecad.py path/to/freecadcmd  # 在 FreeCAD 中測試附加模組
```

第二項測試會建置附加模組，將其安裝至空白的 FreeCAD 使用者設定檔，並開啟 [`tests/files`](tests/files/README.md) 中的檔案：比較實體數量、體積及邊界框與 SolidWorks 從相同零件匯出的 STEP 是否一致。

兩項測試都會在每次推送程式碼至 GitHub 時執行。

若檔案中任何單一資料串流解壓後超過 256 MB、所有資料串流合計超過 1 GB，或組合件包含超過 100,000 個元件，程式會拒絕該檔案並顯示訊息。

## Parasolid 結構描述檔

未隨專案提供，因為這些檔案屬於 Siemens。內建資訊涵蓋 SolidWorks 零件。

若程式要求提供，請從 SolidWorks 安裝目錄複製 `pschema` 與 `schema_18` 至 `schemas/`。

## 授權條款

openSW 是自由軟體，僅依 GNU Affero General Public License v3.0（AGPL-3.0-only）授權，請參閱 [`LICENSE`](LICENSE) 與 [`NOTICE`](NOTICE)。

以下為簡要說明，正式授權條款文字具有優先效力：

- 你可以基於任何目的使用、研究、複製及修改本軟體。
- 若散布本軟體，不論是否修改，都必須使用相同授權條款，並提供原始碼。
- 若透過網路提供修改版本供他人使用（例如網路服務），必須向使用者提供完整原始碼（第 13 條）。
- 本軟體不提供任何保固。

## 法律聲明

本專案的互通性研究使用作者自己擁有的檔案。本儲存庫不包含任何 SolidWorks 或 Parasolid 程式碼。

openSW 與 Dassault Systèmes 或 Siemens 均無關聯；SolidWorks 與 Parasolid 是各自所有權人的商標。
