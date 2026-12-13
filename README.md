# <img src="freecad/icon.svg" alt="" width="40" align="top"> openSW

[![CodeQL](https://github.com/cehaho/OpenSW/actions/workflows/github-code-scanning/codeql/badge.svg)](https://github.com/cehaho/OpenSW/actions/workflows/github-code-scanning/codeql)

不需安裝 SolidWorks，即可將 SolidWorks 零件檔案（`.SLDPRT`）轉換為 Parasolid（`.x_t`）與 STEP。在網頁中檢視零件、組合件（`.SLDASM`）與工程圖（`.SLDDRW`）。

**線上試用：<https://cehaho.github.io/OpenSW/>**——你的檔案不會上傳到任何伺服器：它會在你的瀏覽器中讀取與轉換。

以下是該頁面的三個範例，依頁面實際呈現方式展示：

**零件**——NIST PMI 測試模型 FTC 08，其 DimXpert PMI 顯示在對應的特徵處，以及該檔案的屬性。

![帶有 DimXpert PMI 的 NIST 零件](docs/screenshots/part.png)

**組合件**——NIST MTC CRADA 箱體，36 個零組件取自組合件所儲存的顯示網格，以及其物料清單（BOM）。

![NIST 組合件與其物料清單](docs/screenshots/assembly.png)

**工程圖**——一塊 2×4 LEGO 積木：視圖、尺寸、標題欄與著色視圖，以及圖頁所顯示的連結文字。

![LEGO 積木工程圖](docs/screenshots/drawing.png)

## 它讀取什麼、不讀取什麼

openSW 顯示檔案所包含的內容，依 SolidWorks 儲存的原樣呈現。它不重新計算任何東西：不重新產生（regeneration）、不重新鑲嵌（retessellation）、不由幾何計算質量。它是一個用於互通性的檔案讀取工具，不是 CAD 核心，也不是 API。

| | 讀取 | 不讀取 |
|---|---|---|
| **零件** | 已儲存組態的精確實體（Parasolid B-rep → `.x_t`、STEP）、顏色、面名稱 | 特徵樹（特徵、方程式、歷程）：你取得的是最終實體，而不是它是如何建構的 |
| | 放置於模型中的草圖：在 3D 視圖中顯示，匯出為僅包含其曲線的 STEP | 草圖尺寸與限制條件；較舊存檔的草圖 |
| | DimXpert PMI：尺寸與其公差、幾何公差、基準與基準參考框架、它們所套用的特徵及其名義幾何；在 3D 視圖中顯示，各自位於其特徵處 | 尺寸的名義值（SolidWorks 不寫入此值，它是量測幾何而得）；SolidWorks 在螢幕上放置每個註記的位置；儲存時未附幾何的特徵（圓角）上的註記；非以 DimXpert 建立的 PMI |
| | 屬性：摘要、自訂與各組態專屬屬性、組態名稱、材料與密度、預覽影像 | 未連同幾何一起儲存之組態的幾何（頁面會說明哪些組態有儲存幾何） |
| | 質量、體積、面積、質心與質心處的慣性，**前提是 SolidWorks 有儲存這些資料**（當某個屬性連結到它們時，SolidWorks 就會儲存） | SolidWorks 未儲存的質量屬性 |
| **組合件** | 零組件與依零件檔案彙整的物料清單（→ CSV）、放置位置、隱藏、抑制與排除於 BOM 之外的狀態、每個實例所顯示的組態，連同其零件檔案時還包括每個零件的屬性與 CSV 中的材料、結合（名稱、類型、它們所連結的零組件、距離結合的數值）、顯示網格（→ STL）；連同其零件檔案時，還包括精確的 STEP 組合件，以及依實例放置的零件草圖與 DimXpert PMI | 角度結合的數值與結合所固定的面；組態；精確幾何（該幾何位於零件中） |
| **工程圖** | 圖頁、線條（連同其線型）、圓弧、文字（字型、顏色）、表格、影像、模型視圖邊線（投影視圖、細部視圖、斷裂視圖、裁剪視圖、移除隱藏線視圖）、取自 SolidWorks 所儲存顯示網格的著色視圖、依繪製原樣呈現的尺寸與其公差（→ SVG、DXF）；連結文字（`$PRP:"…"`）連同其顯示的值；以數值表示的尺寸值（長度、半徑、直徑、角度）與長度公差；SolidWorks 為每張圖頁保留的影像 | 尺寸所量測的邊線；徑向尺寸是 R 還是 Ø（文字本身所示者除外）；角度公差；剖面線、中心標記、圖頁格式；組合件放置其零件的位置（該資訊位於組合件檔案中） |

未讀取的內容會在記錄（log）中計數，而非被隱藏。

## 安裝

```sh
git clone https://github.com/cehaho/OpenSW
cd OpenSW
pip install -e ".[occ]"
```

Python 3.10+。`occ` 額外套件（OpenCASCADE）僅在網頁應用程式的 3D 視圖需要時才用得到。

## 轉換

```sh
python tools/convert.py part.SLDPRT -o out/    # .x_t 和 .STEP
python tools/convert.py --help
```

## 網頁應用程式

```sh
python tools/webui.py                          # http://127.0.0.1:8765
```

拖放一個零件，下載 `.x_t` 或 STEP，並以 3D 檢視：點擊一個面即可讀取其名稱 `F<node>`；檢視立方體可將其轉到標準視圖。「草圖」開關會疊加顯示零件的草圖，也可下載僅含草圖、不含實體的 STEP。「PMI」開關會顯示其 DimXpert 註記，每個註記都從其特徵引出。該頁面支援六種使用人數最多的語言：英文、中文、印地文、西班牙文、法文與阿拉伯文。
在此處，檔案會傳送到這個本機伺服器；上傳的檔案會在轉換後刪除，結果會在 30 分鐘後刪除。`PORT` 與 `OPENSW_HOST` 用於設定位址；在公開伺服器上，請在其前方設置需要驗證的反向代理。

## 在瀏覽器中，無需伺服器

這就是發布於 <https://cehaho.github.io/OpenSW/> 的頁面。若要自行建置：

```sh
python tools/pages.py                          # 寫入 _site/
```

`_site/` 是同一個頁面，可由任何靜態主機代管（GitHub Pages）：轉換器在瀏覽器中透過 [Pyodide](https://pyodide.org) 執行，3D 視圖則使用 [occt-import-js](https://github.com/kovacsv/occt-import-js)（WebAssembly 版的 OpenCASCADE）。檔案永遠不會離開瀏覽器：不會上傳任何東西，只會下載頁面與其程式庫。產生的 STEP 與桌面版相同，僅最後幾位數字（WebAssembly 的 `sin`/`cos`）與 LF 換行符號有所不同。

## 在 FreeCAD 中

`freecad/` 是適用於 [FreeCAD](https://www.freecad.org) 1.0 或更新版本的匯入工具：SolidWorks 零件、組合件與工程圖會出現在**檔案 > 開啟**中。

```sh
python tools/freecad_addon.py                  # 寫入 _freecad/OpenSW/
```

將 `_freecad/OpenSW/` 複製到 FreeCAD 的 `Mod` 目錄，然後重新啟動 FreeCAD。零件會以其精確本體形式匯入，每個本體為一個物件，並附帶其草圖（真正的 Sketcher 草圖，無限制條件）；當組合件的零件檔案位於其旁邊時，組合件是精確的，否則為顯示網格；工程圖則以平面幾何形式匯入。[`freecad/README.md`](freecad/README.md) 說明了預期行為。

## 組合件

網頁應用程式會以 SolidWorks 儲存在組合件中的顯示網格，以 3D 顯示組合件（`.SLDASM`）：零組件、放置位置、隱藏與抑制狀態。不是精確幾何，精確幾何仍保留在零件中。它可下載為 STL（二進位、毫米、零組件已放置）。檔案屬性會列出其零組件，並依零件檔案計數（不含已抑制與排除於 BOM 之外的零組件），以及其結合；零組件清單可下載為 CSV。連同其零件檔案一起拖放時，每一行 CSV 還會帶有零件檔案對自身的描述：其材料與自訂屬性（零件編號、說明、連結的質量……），每個屬性名稱一欄，依零件所寫的原樣呈現。

```python
from sldprt.assembly import read_assembly, to_stl, to_view

asm = read_assembly("assembly.SLDASM")
open("assembly.stl", "wb").write(to_stl(asm))
```

將組合件連同其零件檔案一起拖放（一次多個檔案，或一個 zip），它便會改為下載為精確的 STEP 組合件：每個零件依其自身幾何寫入一次，每個實例依組合件所述放置。次組合件會被展開攤平；未提供的零件會被略過，並在記錄中具名。與 SolidWorks 相同，它會略過已抑制與隱藏的零組件。在八個測試組合件上，每個實體的體積與質心都與 SolidWorks 匯出的 STEP 相同。

```python
from sldprt.load import load_model
from sldprt.step_assembly import write_step_assembly

parts = {name: load_model(name) for name in ("cube.SLDPRT", "cylinder.SLDPRT")}
report = write_step_assembly(read_assembly("assembly.SLDASM"), parts, "assembly.STEP")
print(report.instances, report.missing)
```

## 工程圖

網頁應用程式也會將 SolidWorks 工程圖（`.SLDDRW`）逐張圖頁顯示為 SVG：線條、圓弧、文字（字型、大小、粗體、顏色、Ø ± ° 符號）、表格儲存格與模型視圖。點擊一條筆畫即可讀取其名稱。不重新計算任何東西：筆畫就是 SolidWorks 寫入檔案的那些。它可下載為毫米單位的 DXF R12（有多張圖頁時，為每張圖頁一個 DXF 的 zip），每張圖頁也可下載為 SVG。在 DXF 中，顏色會四捨五入到最接近的純 AutoCAD 顏色，填滿的箭頭會變成外框。

```python
from sldprt.drawing import read_drawing, to_dxf, to_svg

drawing = read_drawing("plan.SLDDRW")
svg = to_svg(drawing.active)
open("plan.dxf", "w", encoding="cp1252").write(to_dxf(drawing.active))
```

較舊 SolidWorks 版本的工程圖也能讀取，包括尺寸。著色視圖以工程圖為每個零件儲存的顯示網格繪製。對於組合件視圖，工程圖並未說明組合件將其零件放置於何處：將工程圖連同其組合件檔案一起拖放（一次多個檔案，或一個 zip），視圖便會著色；單獨拖放時，它只顯示邊線。尚未顯示：中心標記與剖面線。

## 檔案屬性

對於任何零件、組合件或工程圖，網頁應用程式都會顯示檔案對自身的描述，依儲存原樣讀取，不計算任何東西：摘要（標題、作者、關鍵字……）、建立與儲存日期及儲存者、自訂屬性（連同連結屬性的運算式），以及零件的每個組態連同其專屬屬性、材料與密度，以及是否已儲存其幾何。質量、體積、質心與慣性僅在 SolidWorks 有寫入時才會出現，而當自訂屬性連結到它們時，SolidWorks 就會寫入。每個值都已在為此目的製作的零件上，與 SolidWorks API 讀回的結果核對過。
檔案所保留的預覽也會顯示，點擊時以其儲存大小呈現：PNG 預覽與較大的 Windows 點陣圖。工程圖會保留它曾顯示過的每張圖頁的影像；預覽會跟隨所顯示的圖頁。

```python
from sldprt import open_container
from sldprt.properties import read_properties

info = read_properties(open_container("part.SLDPRT"))
print(info["resume"], [c["nom"] for c in info["configurations"]])
```

這些屬性透露的資訊可能比你想像的還多（檔案是從哪個資料夾儲存的、由誰儲存）：分享零件前值得看一看。

## Parasolid 結構描述（schemas）

未包含：它們是 Siemens 的檔案。內建的事實涵蓋 SolidWorks 零件。若有需要，請將 `pschema` 與 `schema_18` 從你的 SolidWorks 安裝目錄複製到 `schemas/`。

## 授權

openSW 是自由軟體，採用 GNU Affero General Public License v3.0 only（AGPL-3.0-only），見 [`LICENSE`](LICENSE) 與 [`NOTICE`](NOTICE)。
簡言之，且以授權條文為準：

- 你可以為任何目的使用、研究、複製與修改它。
- 若你散布它，無論是否經過修改，都必須以相同授權散布，並附上其原始碼。
- 若你讓人們透過網路使用修改過的版本（例如網路服務），你必須向他們提供其完整原始碼（第 13 條）。
- 它不附帶任何保固。

## 法律事項

這是針對作者所擁有檔案的互通性工作。本儲存庫不包含任何 SolidWorks 或 Parasolid 程式碼。openSW 與 Dassault Systèmes 或 Siemens 無關；SolidWorks 與 Parasolid 為其各自擁有者的商標。
