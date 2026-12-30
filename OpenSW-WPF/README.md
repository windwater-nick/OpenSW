# OpenSW 本機 GUI v1.0.1 (PowerShell + WPF)

本工具的主要目的是把**新版
SolidWorks 產生的檔案轉成中繼檔**（STEP / Parasolid / DXF / SVG），
供舊版 SolidWorks 開啟；舊版檔案本身能否在 OpenSW 開啟不是主要目標。

以 Windows PowerShell 5.1 + WPF 做外殼，引用未修改的
[cehaho/OpenSW](https://github.com/cehaho/OpenSW) 專案（Python），
提供載入檔案、3D 預覽（轉動/縮放/平移）、轉檔匯出。
**OpenSW 專案檔案不做任何變動**：GUI 與 bridge 都放在專案資料夾之外，
只把專案的 `src/`、`tools/` 加入 Python 路徑並呼叫其函式。

## 檔案

| 檔案 | 用途 |
|---|---|
| `OpenSW_GUI.cmd` | 雙擊啟動（STA + ExecutionPolicy Bypass） |
| `OpenSW_GUI.ps1` | WPF 介面（UTF-8 with BOM，PowerShell 5.1 可直接讀中文） |
| `opensw_bridge.py` | GUI 與 OpenSW 之間的橋接，輸出 JSON；不寫入專案 |

建議擺放方式（GUI 會自動偵測，也可在「設定」選單改路徑）。
專案資料夾放在 GUI 資料夾內（「設定 > 下載/更新 OpenSW 專案」即下載到此位置）：

```
OpenSW-WPF\
├───opensw_bridge.py
├───OpenSW_GUI.cmd
├───OpenSW_GUI.ps1
└───OpenSW-main\
    ├───pyproject.toml
    ├───src\
    └───tools\
```

也允許專案資料夾與 GUI 資料夾並排擺放（GUI 會偵測上層目錄的 `OpenSW-main`）：

```
OpenSW-WPF\
├───OpenSW-main\
└───OpenSW-WPF\
```

下載功能另外保留 `LICENSE`、`NOTICE` 兩個授權檔（上圖未列）。
舊版的 `OpenSW_main`、`OpenSW` 資料夾仍可被自動偵測使用，不會被自動改名或刪除。

## 前置需求

- Windows 10/11、Windows PowerShell 5.1（系統內建）
- Python 3.10+（指令固定 `py -3`）
- `py -3 -m pip install olefile defusedxml`（OpenSW 基本相依；
  defusedxml 是新版 OpenSW 安全讀取檔案內 XML 需要的套件，
  缺少時部分零件會出現
  `ContainerError: reading this file needs the Python module defusedxml`）
- 零件（.SLDPRT）3D 預覽另需 OpenCASCADE **7.9**：
  `py -3 -m pip install "cadquery-ocp-novtk>=7.9,<8"`
  （不需 VTK，且有 Python 3.14 的 Windows wheel）。
  **不要裝 OCP 8**（`cadquery-ocp` 8.x）：OCCT 8 將集合型別改名
  （`TDF_LabelSequence`、`TopTools_IndexedMapOfShape` 移到
  `OCP.collections`），OpenSW 的零件預覽會出現
  `ImportError: cannot import name 'TDF_LabelSequence' from 'OCP.TDF'`。
  未安裝或版本不相容時零件改顯示檔案內存的預覽圖，
  轉檔功能不受影響。組立（.SLDASM）預覽用檔案內的顯示網格，不需 OCP。

啟動時自動檢查環境，也可由「設定 > 檢查環境」手動執行。
左下角與「設定」選單有「安裝 Python」「安裝套件 OCC/olefile/defusedxml」：Python 未安裝或
低於 3.10 時前者可用，以 `winget install --id Python.Python.3.14 --source winget`
安裝（指定來源避開 msstore 不存在時出錯，如 Windows Sandbox；
已符合 3.10 以上即反灰）；OCC 未安裝／版本不相容（OCP 8），或
olefile、defusedxml 任一未安裝時後者可用，在專案資料夾執行
`py -3 -m pip uninstall -y cadquery-ocp cadquery-ocp-novtk` 後
`py -3 -m pip install -e . "cadquery-ocp-novtk>=7.9,<8" olefile defusedxml`
（OCC 已安裝且相容時只補缺的小套件），全部已安裝且相容才反灰。
環境檢查紀錄會逐項顯示 olefile／defusedxml／OpenCASCADE 的已安裝版本
（OpenCASCADE 另含相容性）狀態。
安裝在獨立主控台視窗執行，關閉視窗後 GUI 自動重新檢查環境並更新按鈕狀態。

「設定 > 下載/更新 OpenSW 專案」會從 GitHub 下載 cehaho/OpenSW 最新
main.zip 到暫存目錄，解壓驗證後只保留 `src`、`tools`、`pyproject.toml`、
`LICENSE`、`NOTICE`，換版到腳本目錄下的 `OpenSW-main` 資料夾，
下載的 zip 自動刪除。現有 `OpenSW-main` 會先改名備份
（`OpenSW-main.bak-時間`，不自動刪除）；目標若是 git checkout 則中止
不覆蓋，請改用 `git pull`。舊的 `OpenSW_main`、`OpenSW` 資料夾仍可被自動偵測使用。

## 執行環境

- Windows PowerShell 5.1（不支援 PowerShell 7 / pwsh；以 pwsh 啟動會自動轉交 5.1）。
  雙擊 `OpenSW_GUI.cmd` 啟動。

## 功能

- **Menu Bar**：檔案（載入、轉檔匯出子選單，依檔案類型啟用對應格式）、
  檢視（透視/無透視、顯示模式、縮放、七種視角）、
  設定（OpenSW 專案資料夾、下載/更新 OpenSW 專案、側欄/紀錄開關、檢查環境、安裝 Python/套件）、
  說明（環境需求：Task Dialog 式視窗，含相依套件版本需求、OpenSW GitHub
  超連結，左下四個安裝按鈕可個別安裝 Python/OCC/olefile/defusedxml，
  執行前顯示安裝指令代碼確認，代碼可反白選取複製；四按鈕不反灰，
  已符合需求者改為執行反灰；安裝 Python 另提供下載安裝方式）。

- **載入**：按鈕多選或拖放 `.SLDPRT` / `.SLDASM` / `.SLDDRW`。
  載入對話框的檔案類型下拉可分開篩選：全部 SolidWorks 檔案（預設）、
  零件、組立、工程圖、所有檔案，並記住本次執行中上次選的類型；
  要組立連同零件一起多選時請用「全部」類型，供精確 STEP 匯出；
  未多選的零件會依原始引用路徑／同資料夾／遞迴子資料夾自動尋找
  （見下方「組立零件尋找」）。
  載入新檔案時會先清空上一檔案的預覽；若新檔案無法預覽（例如
  `AssemblyError: no visible component has a mesh`），預覽區會保持
  清空並顯示提示，不會殘留上一檔案畫面，此時仍可嘗試轉檔匯出。
  開啟完成（或失敗）時紀錄會顯示共花費時間，例如
  `開啟完成: 傳動組.SLDASM; 共花費 7.2 秒。`，狀態列同步顯示。
  紀錄與側欄「目前檔案」會顯示最後存檔的 SolidWorks 版本
  （讀檔案內 `_MO_VERSION_<n>` 戳記對照年份，如 11000 = 2018、
  19000 = 2026），紀錄另附建立／最後修改日期（UTC，讀
  `docProps/core.xml`）。建立時的版本存在 History/Biography
  紀錄中，格式尚未解碼，暫不顯示。
- **3D 預覽**：左鍵拖曳轉動、滾輪縮放、右鍵拖曳平移、雙擊適合視窗；
  工具列有等角/前視/上視/右視。零件為精確實體經 STEP + OpenCASCADE
  網格化（保留面顏色）；組立為 SolidWorks 顯示網格（非精確幾何）。
- **投影**：無透視（正交，預設，比照 CAD）/ 透視可切換，切換時模型大小保持不變。
- **顯示模式**：塗彩 / 帶邊線塗彩（預設）/ 線架構（隱藏不可見邊線，
  以背景同色遮擋體擋住後方邊線）。零件邊線為 OpenCASCADE 精確邊線，
  組立邊線由顯示網格面邊界推導（近似）；紀錄會註明邊線段數與來源。
  邊線寬度為模型空間尺寸，極端縮放時粗細會隨之變化。
  工程圖顯示圖頁預覽圖（2D），向量內容走 DXF/SVG 匯出。
  多圖頁工程圖會在預覽區上方顯示圖頁分頁籤，點選逐頁切換
  檔案內存的各圖頁預覽圖（預設顯示存檔時的啟用圖頁，拖曳平移／
  滾輪縮放照常可用）；內存圖解析度固定，放大會糊，某圖頁若沒存
  預覽圖會顯示提示。需要清晰向量內容請匯出 DXF/SVG。
- **轉檔匯出**：
  - 零件：STEP、Parasolid `.x_t`、草圖 STEP
  - 組立：STL（顯示網格）、STEP（精確，需零件檔）、BOM CSV
  - 工程圖：DXF R12、SVG（多圖頁自動打包 `.zip`）
- 轉檔在背景程序執行，介面不凍結；紀錄區顯示未讀取項目與警告，
  匯出完成（或失敗）時會在紀錄末尾顯示共花費時間，例如
  `匯出完成: ... exact STEP, 77 instance(s) of 45 part(s); 共花費 5 分 42 秒。`
  組立 STEP 匯出後另附完整 STEP 報告（寫入／抑制／隱藏／缺少／
  無法讀取／無實體可寫的實例與零件種類數、零件來源統計與結論），
  不完整時狀態列也會提示缺少的實例數。

## 組立零件尋找：原始引用路徑與遞迴子資料夾

組立預覽、STL 與 BOM 只用組立檔內存的顯示網格與組件樹，
不需要零件檔；但 **STEP 精確組立的精確幾何來自零件檔**，
匯出時 GUI 會依下列順序以檔名（不分大小寫）尋找每個零件：

1. **多選參考零件**：載入組立時一併多選選入的零件檔，優先使用。
2. **SolidWorks 原始引用路徑**：追溯組立檔內儲存的原始引用路徑
   （`swPath`），該路徑的檔案仍存在時直接使用。檔案搬移、換電腦
   後原始路徑通常失效，此時自動改用下面兩種方式。
3. **組立同資料夾**：與組立檔放在同一個資料夾的零件。
4. **遞迴子資料夾**：組立檔所在資料夾以下所有子資料夾內的零件。

同檔名但不同內容的零件出現在多個位置時，GUI 不會默默任選一個：
該零件列為「同名衝突未採用」並視為缺件（內容完全相同的副本則
自動採用其中一份）。抑制與隱藏的組件不需零件檔，STEP 亦不寫入，
屬正常略過。

匯出完成（或失敗）後，紀錄會附完整 STEP 報告：組件總數、寫入、
抑制略過、隱藏略過、缺少零件檔、無法讀取、無實體可寫的實例與
零件種類數（問題項目附檔名與數量），以及零件來源統計
（多選／原始路徑／同資料夾／子資料夾）與完整／不完整結論。
結論不完整的 STEP 是缺件的組立，不要當完整組立使用。

實務注意：

- 若出現缺件、同名衝突或無法轉檔的情況，請將組立檔與全部
  子零組件**扁平化存放（合併至單一資料夾）**後再嘗試執行轉檔；
  合併時若有同檔名衝突，不要覆蓋，同名但不同內容的零件會被
  誤認為同一個零件，需先在 SolidWorks 內改名，或改用多選
  參考零件方式逐一指定。
- 預覽失敗不代表不能轉檔：例如組立顯示網格缺失出現
  `AssemblyError: no visible component has a mesh` 時，只要零件
  找得到，仍可匯出 STEP 精確組立與 BOM。

## 新舊版本檔案開啟說明

OpenSW 讀取的是檔案內儲存的實體/網格/圖面資料，能否開啟取決於
存檔的 SolidWorks 版次（以最後存檔版本為準，不是建立版本）。
依上游測試樣本與實測證據分級如下（2026-12-29 查證）：

**有測試樣本實證**
- **SolidWorks 2018**：零件（NIST PMI 測試件）；本 GUI 亦以 2018
  環境檔案實測零件/組立/工程圖預覽與匯出。
- **SolidWorks 2021**：零件（上游測試樣本）。
- **SolidWorks 2026**：零件、組立、工程圖皆有上游測試樣本，
  涵蓋最完整。

**推論可穩定開啟（無逐年樣本）**
- **2015–2017、2019、2020、2022–2025**：2015 年起 SolidWorks
  改用自有 block 容器，OpenSW 即針對此格式開發，同一家族內
  格式連續，預期可讀，但上游未提供這些年份的測試樣本，
  不逐年保證。細部差異：草圖只讀內部版號 11000（2018）以上的
  存檔，共用草圖 instance 只讀 12000（2019）以上，較舊者會被
  回報略過，不影響實體轉檔。

**不支援 / 未驗證**
- **2014 及以前**（含 2007、2001Plus）：舊 OLE 容器時代，
  `Contents/DisplayLists__ZLB` 等壓縮 stream 上游未處理，
  工程圖會出現
  `DrawingError: no Contents/DisplayLists stream: not a drawing`；
  零件/組立亦無樣本驗證。此類舊檔本來就能由舊版 SolidWorks
  直接開啟，不在本工具的轉換目標內。
- **2027 以後**：尚未驗證。

實務結論：**2019–2026 的檔案可期待穩定轉換**（2021、2026 有
樣本背書），2015–2018 大致可用，2014 以前不支援。中繼檔若要
給很舊的 SolidWorks（如 2007/2001Plus）匯入，STEP 通常比
Parasolid `.x_t` 安全，`.x_t` 的 schema 版本太新時舊版會拒收。

注意：OpenSW 上游仍在快速開發，函式位置與欄位名稱可能變動
（2026-12 上游把 `to_view`/`to_stl` 移到 `sldprt.assembly_export`、
`to_dxf`/`to_svg` 移到 `sldprt.drawing_export`，欄位名由法文改為
英文）。v1.0.1a 起 GUI bridge 同時相容新舊兩種 API，「下載/更新
OpenSW 專案」後可直接使用新版；舊版 OpenSW 資料夾亦可繼續使用。
若仍出現 `ImportError`，請回報錯誤訊息全文。

## 解析度與縮放自適應（720P~4K、100%~250%）

- 啟動時宣告 Per-Monitor DPI Awareness V2；WPF 全程以 DIP 排版，
  Windows 依系統縮放換算，不手動乘 DPI（避免重複放大、模糊）。
- 初始視窗依螢幕工作區 DIP 尺寸計算並置中，不超出畫面。
- 工具列 `WrapPanel` 自動換行；3D 區佔滿剩餘空間（`*` 欄列）。
- 視窗寬度 < 760 DIP（約 720P@250%）自動收合側欄與操作提示，
  760~1100 DIP 側欄縮窄，> 1100 DIP 完整展開；側欄/紀錄也可手動開關，
  分隔線可拖曳調整。
- 字體與控件尺寸皆為 DIP，250% 下物理大小正確放大、保持銳利。

## 已知限制

- OpenSW 是唯讀檔案解析器：不重算特徵樹、不重新網格化、不算未儲存的
  質量性質；只顯示檔案儲存的最終實體/網格（詳見專案 README）。
- 組立精確 STEP 需要零件檔齊全，缺件會在 STEP 報告中列出並略過；
  零件依原始引用路徑／同資料夾／遞迴子資料夾尋找，仍缺件或
  無法轉檔時請扁平化合併至單一資料夾再試（見上方「組立零件尋找」）。
- 工程圖不支援的項目（剖面線、中心標記等）依 OpenSW 本身限制。
- 零件出現 `LoadError: ... no Parasolid partition found` 表示檔案內
  找不到 Parasolid 幾何資料（`Config-*-Partition`）：空零件／只有草圖、
  特徵全被抑制、組態幾何未存檔，或格式 OpenSW 無法讀取。
  只有曲面本體（無實體）不會造成此錯誤，OpenSW 支援曲面零件的
  STEP 匯出（sheets）。此時預覽退回檔案內存圖，STEP/Parasolid
  匯出仍會失敗；請在 SolidWorks 確認本體與組態後另存再試。
- v1 已在 Windows 實機執行：GUI 可載入預覽、組立可轉動/縮放/平移；
  發現「檢查環境」按鈕因變數未指派而失效（v1.8 已修復，並改為啟動自動檢查）。
  零件若只能看固定視角，表示 OpenCASCADE 未安裝、顯示的是 2D 後備預覽圖
  （GUI 會以橫幅明示，且該圖可縮放/平移）；按「安裝套件 OCC/olefile/defusedxml」
  裝好相容的 OCC 7.9 後重新載入即可 3D 轉動。

## 授權注意

OpenSW 為 AGPL-3.0-only。本 GUI 僅呼叫未修改的專案；若要散布
（尤其修改後或以網路服務提供），須遵守 AGPL 條款並附原始碼。
