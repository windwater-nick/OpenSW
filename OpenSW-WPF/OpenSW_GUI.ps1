# OpenSW 本機 GUI v1.0.0 (PowerShell 5.1 + WPF)
# v1.0.0: 版號重新起算 (原 v1.11); GUI 標題加版號; README 加新舊版本檔案開啟說明
# v1.11: 專案資料夾改名 OpenSW-main (舊 OpenSW_main/OpenSW 保留自動偵測後備)
# v1.10: 設定選單新增下載/更新 OpenSW 專案 (main.zip, 修剪保留 src/tools/pyproject.toml/LICENSE/NOTICE,
#        備份換版至腳本目錄 OpenSW-main, zip 自動刪除); Python >= 3.10 時安裝 Python 反灰
# v1.9.1: 安裝 Python 改加 --source winget, 避開 msstore 來源不存在時出錯 (如 Sandbox)
# v1.9: 左下角與設定選單新增安裝 Python 3.14 / OCC, 依環境檢查啟用或反灰
# v1.8: 適合視窗改投影包圍盒計算 (正交不再偏小), 上/下視正 90 度
# 引用未修改的 OpenSW 專案 (Python) 進行載入、3D 預覽、轉檔匯出。
# 本腳本與 opensw_bridge.py 放在 OpenSW 專案資料夾之外，不變動專案檔案。
#
# 執行方式: 雙擊 OpenSW_GUI.cmd，或
#   powershell -STA -ExecutionPolicy Bypass -File .\OpenSW_GUI.ps1

# 本腳本僅支援 Windows PowerShell 5.1 (.NET Framework);
# PowerShell 7 (pwsh) 下 Add-Type 組件版本衝突無法編譯網格元件,
# 偵測到就自動轉交 powershell.exe 執行。
if ($PSVersionTable.PSEdition -eq 'Core') {
    $ps51 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path $ps51) {
        Start-Process $ps51 -ArgumentList @('-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    } else {
        [void][System.Reflection.Assembly]::LoadWithPartialName('System.Windows.Forms')
        [void][System.Windows.Forms.MessageBox]::Show(
            '本程式需要 Windows PowerShell 5.1，無法在 PowerShell 7 (pwsh) 下執行。',
            'OpenSW GUI', 'OK', 'Error')
    }
    return
}

# WPF 需要 STA 執行緒；不是就自我重啟。
if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    $exe = (Get-Process -Id $PID).Path
    Start-Process $exe -ArgumentList @('-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    return
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms

# Per-Monitor DPI Awareness V2: 在建立視窗前宣告，WPF 以 DIP 排版，
# Windows 依 100%~250% 縮放自動換算，不要再手動乘 DPI (會重複放大)。
try {
    Add-Type -Namespace OpenSwGui -Name Dpi -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool SetProcessDpiAwarenessContext(System.IntPtr value);
'@
    [void][OpenSwGui.Dpi]::SetProcessDpiAwarenessContext([IntPtr](-4))
} catch { }

# 網格建構用小型 C# 輔助 (Add-Type 內嵌)：base64 float32 三角形湯 -> MeshGeometry3D，
# 依面顏色分組、計算平面法向量。純 PowerShell 逐三角形迴圈在大模型會太慢。
if (-not ('OpenSwGui.MeshBuilder' -as [type])) {
    # 組件引用: 5.1 下兩者皆 .NET Framework 4.0, 版本一致。
    $refs = @('PresentationCore', 'WindowsBase')
    try {
        Add-Type -ReferencedAssemblies $refs -ErrorAction Stop -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Windows.Media;
using System.Windows.Media.Media3D;

namespace OpenSwGui
{
    public static class MeshBuilder
    {
        // positions: little-endian float32, 9 floats per triangle.
        // faceTriangles[i]: triangle count of face i; faceColors[i]: "#RRGGBB".
        public static Model3DGroup Build(byte[] positions, int[] faceTriangles, string[] faceColors)
        {
            var byColor = new Dictionary<string, List<int>>();
            var order = new List<string>();
            int tri = 0;
            for (int f = 0; f < faceTriangles.Length; f++)
            {
                string color = (faceColors != null && f < faceColors.Length && !string.IsNullOrEmpty(faceColors[f]))
                    ? faceColors[f] : "#8FA8C8";
                List<int> list;
                if (!byColor.TryGetValue(color, out list))
                {
                    list = new List<int>();
                    byColor[color] = list;
                    order.Add(color);
                }
                for (int k = 0; k < faceTriangles[f]; k++) list.Add(tri++);
            }

            var group = new Model3DGroup();
            foreach (string color in order)
            {
                var tris = byColor[color];
                var pos = new Point3DCollection(tris.Count * 3);
                var nor = new Vector3DCollection(tris.Count * 3);
                var idx = new Int32Collection(tris.Count * 3);
                foreach (int t in tris)
                {
                    int o = t * 36; // 9 floats * 4 bytes
                    var p = new Point3D[3];
                    for (int v = 0; v < 3; v++)
                    {
                        p[v] = new Point3D(
                            BitConverter.ToSingle(positions, o + v * 12),
                            BitConverter.ToSingle(positions, o + v * 12 + 4),
                            BitConverter.ToSingle(positions, o + v * 12 + 8));
                    }
                    Vector3D n = Vector3D.CrossProduct(p[1] - p[0], p[2] - p[0]);
                    if (n.LengthSquared > 0) n.Normalize(); else n = new Vector3D(0, 1, 0);
                    int baseIndex = pos.Count;
                    for (int v = 0; v < 3; v++)
                    {
                        pos.Add(p[v]);
                        nor.Add(n);
                        idx.Add(baseIndex + v);
                    }
                }
                var mesh = new MeshGeometry3D { Positions = pos, Normals = nor, TriangleIndices = idx };
                mesh.Freeze();
                var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(color));
                brush.Freeze();
                var material = new MaterialGroup();
                material.Children.Add(new DiffuseMaterial(brush));
                material.Children.Add(new SpecularMaterial(new SolidColorBrush(Color.FromArgb(60, 255, 255, 255)), 40));
                material.Freeze();
                var back = new DiffuseMaterial(brush);
                back.Freeze();
                var model = new GeometryModel3D(mesh, material) { BackMaterial = back };
                model.Freeze();
                group.Children.Add(model);
            }
            group.Freeze();
            return group;
        }

        // Whole mesh in one flat colour: the occluder for hidden-line mode.
        public static Model3DGroup BuildFlat(byte[] positions, string color)
        {
            int tris = positions.Length / 36;
            var pos = new Point3DCollection(tris * 3);
            var nor = new Vector3DCollection(tris * 3);
            var idx = new Int32Collection(tris * 3);
            for (int t = 0; t < tris; t++)
            {
                int o = t * 36;
                for (int v = 0; v < 3; v++)
                {
                    pos.Add(new Point3D(
                        BitConverter.ToSingle(positions, o + v * 12),
                        BitConverter.ToSingle(positions, o + v * 12 + 4),
                        BitConverter.ToSingle(positions, o + v * 12 + 8)));
                    nor.Add(new Vector3D(0, 1, 0));
                    idx.Add(t * 3 + v);
                }
            }
            var mesh = new MeshGeometry3D { Positions = pos, Normals = nor, TriangleIndices = idx };
            mesh.Freeze();
            var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(color));
            brush.Freeze();
            var material = new EmissiveMaterial(brush);
            material.Freeze();
            var model = new GeometryModel3D(mesh, material) { BackMaterial = material };
            model.Freeze();
            var group = new Model3DGroup();
            group.Children.Add(model);
            group.Freeze();
            return group;
        }

        // Edge segments as diamond-cross-section prisms (WPF has no line
        // primitive). Depth testing hides the invisible edges.
        // segments: little-endian float32, 6 floats per segment.
        public static GeometryModel3D BuildEdges(byte[] segments, double halfWidth, string color)
        {
            int count = segments.Length / 24;
            var pos = new Point3DCollection(count * 8);
            var nor = new Vector3DCollection(count * 8);
            var idx = new Int32Collection(count * 24);
            for (int i = 0; i < count; i++)
            {
                int o = i * 24;
                var a = new Point3D(
                    BitConverter.ToSingle(segments, o),
                    BitConverter.ToSingle(segments, o + 4),
                    BitConverter.ToSingle(segments, o + 8));
                var b = new Point3D(
                    BitConverter.ToSingle(segments, o + 12),
                    BitConverter.ToSingle(segments, o + 16),
                    BitConverter.ToSingle(segments, o + 20));
                Vector3D axis = b - a;
                if (axis.LengthSquared == 0) axis = new Vector3D(1, 0, 0);
                axis.Normalize();
                Vector3D helper = Math.Abs(axis.Y) < 0.9
                    ? new Vector3D(0, 1, 0) : new Vector3D(1, 0, 0);
                Vector3D u = Vector3D.CrossProduct(axis, helper);
                u.Normalize();
                Vector3D v = Vector3D.CrossProduct(axis, u);
                var dirs = new[] { u, v, -u, -v };
                int baseIndex = pos.Count;
                foreach (Point3D end in new[] { a, b })
                {
                    foreach (Vector3D d in dirs)
                    {
                        pos.Add(end + d * halfWidth);
                        nor.Add(d);
                    }
                }
                for (int k = 0; k < 4; k++)
                {
                    int k2 = (k + 1) % 4;
                    idx.Add(baseIndex + k);
                    idx.Add(baseIndex + 4 + k);
                    idx.Add(baseIndex + 4 + k2);
                    idx.Add(baseIndex + k);
                    idx.Add(baseIndex + 4 + k2);
                    idx.Add(baseIndex + k2);
                }
            }
            var mesh = new MeshGeometry3D { Positions = pos, Normals = nor, TriangleIndices = idx };
            mesh.Freeze();
            var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(color));
            brush.Freeze();
            var material = new MaterialGroup();
            material.Children.Add(new DiffuseMaterial(brush));
            material.Children.Add(new EmissiveMaterial(brush));
            material.Freeze();
            var model = new GeometryModel3D(mesh, material) { BackMaterial = material };
            model.Freeze();
            return model;
        }

        // Axis-aligned bounds of the triangle soup:
        // { minX, minY, minZ, maxX, maxY, maxZ }.
        public static double[] Bounds(byte[] positions)
        {
            double[] b = { double.MaxValue, double.MaxValue, double.MaxValue,
                           double.MinValue, double.MinValue, double.MinValue };
            for (int i = 0; i + 12 <= positions.Length; i += 12)
            {
                for (int a = 0; a < 3; a++)
                {
                    double v = BitConverter.ToSingle(positions, i + a * 4);
                    if (v < b[a]) b[a] = v;
                    if (v > b[a + 3]) b[a + 3] = v;
                }
            }
            return b;
        }
    }
}
'@
    } catch {
        [void][System.Windows.Forms.MessageBox]::Show(
            "3D 網格元件 (MeshBuilder) 編譯失敗，無法載入模型。`n" +
            "PowerShell: $($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))`n$($_.Exception.Message)",
            'OpenSW GUI', 'OK', 'Error')
        return
    }
}

$script:Root = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$script:Bridge = Join-Path $script:Root 'opensw_bridge.py'
$script:CurrentFile = $null
$script:ExtraParts = @()
$script:SheetCount = 0
$script:LastOutput = $null
$script:Busy = $false
$script:Job = $null
$script:PreviewKind = 'none'  # none | mesh | image
$script:DisplayMode = 'shaded-edges'  # shaded | shaded-edges | wireframe
$script:ShadedGroup = $null
$script:OccluderGroup = $null
$script:EdgeModel = $null

# 相機狀態 (模型已置中於原點，單位 mm)
$script:Yaw = 35.0
$script:Pitch = 25.0
$script:Distance = 300.0
$script:Radius = 100.0
$script:Projection = 'ortho'  # ortho (無透視, 預設) | persp
$script:OrthoWidth = 500.0
$script:Target = [System.Windows.Media.Media3D.Point3D]::new(0, 0, 0)

function Find-OpenSwFolder {
    $candidates = @(
        (Join-Path $script:Root 'OpenSW-main'),
        (Join-Path (Split-Path $script:Root -Parent) 'OpenSW-main'),
        (Join-Path $script:Root 'OpenSW_main'),
        (Join-Path (Split-Path $script:Root -Parent) 'OpenSW_main'),
        (Join-Path $script:Root 'OpenSW'),
        (Join-Path (Split-Path $script:Root -Parent) 'OpenSW'),
        $script:Root,
        (Join-Path (Get-Location).Path 'OpenSW-main'),
        (Join-Path (Get-Location).Path 'OpenSW_main'),
        (Join-Path (Get-Location).Path 'OpenSW')
    )
    foreach ($c in $candidates) {
        if (Test-Path (Join-Path $c 'src\sldprt')) { return $c }
    }
    return $candidates[0]
}

# 初始視窗依工作區 (DIP) 計算：720P@250% 與 4K@100% 都不超出畫面。
$wa = [System.Windows.SystemParameters]::WorkArea
$initW = [Math]::Min(1600, [Math]::Max(460, $wa.Width * 0.88))
$initH = [Math]::Min(1000, [Math]::Max(340, $wa.Height * 0.88))

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="OpenSW 本機檢視 / 轉檔 v1.0.0" Width="$initW" Height="$initH"
        MinWidth="440" MinHeight="300"
        WindowStartupLocation="CenterScreen" UseLayoutRounding="True"
        SnapsToDevicePixels="True" FontSize="13" AllowDrop="True"
        Background="#F2F3F5">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Padding" Value="10,4"/>
      <Setter Property="Margin" Value="0,0,6,6"/>
      <Setter Property="MinHeight" Value="28"/>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Padding" Value="4,3"/>
      <Setter Property="MinHeight" Value="26"/>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="MinHeight" Value="28"/>
      <Setter Property="Margin" Value="0,0,6,6"/>
    </Style>
  </Window.Resources>
  <Grid>
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition x:Name="LogRow" Height="120"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <!-- Menu Bar -->
    <Menu x:Name="MainMenu" Grid.Row="0" Background="White" BorderBrush="#D8DBE0" BorderThickness="0,0,0,1">
      <MenuItem Header="檔案">
        <MenuItem x:Name="MenuLoad" Header="載入檔案"/>
        <MenuItem Header="轉檔匯出">
          <MenuItem x:Name="MenuExpStep" Header="STEP (.step)" IsEnabled="False"/>
          <MenuItem x:Name="MenuExpParasolid" Header="Parasolid (.x_t)" IsEnabled="False"/>
          <MenuItem x:Name="MenuExpStepAsm" Header="STEP 精確組立 (.step)" IsEnabled="False"/>
          <MenuItem x:Name="MenuExpStl" Header="STL (.stl)" IsEnabled="False"/>
          <MenuItem x:Name="MenuExpBom" Header="BOM 清單 (.csv)" IsEnabled="False"/>
          <MenuItem x:Name="MenuExpDxf" Header="DXF R12 (.dxf)" IsEnabled="False"/>
          <MenuItem x:Name="MenuExpSvg" Header="SVG (.svg)" IsEnabled="False"/>
        </MenuItem>
      </MenuItem>
      <MenuItem Header="檢視">
        <MenuItem Header="透視">
          <MenuItem x:Name="MenuProjOrtho" Header="無透視" IsCheckable="True" IsChecked="True"/>
          <MenuItem x:Name="MenuProjPersp" Header="透視" IsCheckable="True"/>
        </MenuItem>
        <MenuItem Header="顯示">
          <MenuItem x:Name="MenuModeShaded" Header="塗彩" IsCheckable="True"/>
          <MenuItem x:Name="MenuModeShadedEdges" Header="帶邊線塗彩" IsCheckable="True" IsChecked="True"/>
          <MenuItem x:Name="MenuModeWireframe" Header="線架構" IsCheckable="True"/>
        </MenuItem>
        <MenuItem Header="縮放">
          <MenuItem x:Name="MenuZoomIn" Header="放大 (+)"/>
          <MenuItem x:Name="MenuZoomOut" Header="縮小 (-)"/>
          <MenuItem x:Name="MenuFit" Header="適合視窗 (F)"/>
        </MenuItem>
        <MenuItem Header="視角">
          <MenuItem x:Name="MenuViewIso" Header="等角"/>
          <MenuItem x:Name="MenuViewFront" Header="前視"/>
          <MenuItem x:Name="MenuViewBack" Header="後視"/>
          <MenuItem x:Name="MenuViewTop" Header="上視"/>
          <MenuItem x:Name="MenuViewBottom" Header="下視"/>
          <MenuItem x:Name="MenuViewRight" Header="右視"/>
          <MenuItem x:Name="MenuViewLeft" Header="左視"/>
        </MenuItem>
      </MenuItem>
      <MenuItem Header="設定">
        <MenuItem x:Name="MenuSetOpenSw" Header="設定 OpenSW 專案資料夾"/>
        <MenuItem x:Name="MenuDownloadOpenSw" Header="下載/更新 OpenSW 專案"/>
        <MenuItem x:Name="MenuTogglePanel" Header="顯示/關閉 側欄" IsCheckable="True" IsChecked="True"/>
        <MenuItem x:Name="MenuToggleLog" Header="顯示/關閉 紀錄" IsCheckable="True" IsChecked="True"/>
        <MenuItem x:Name="MenuCheck" Header="檢查環境"/>
        <Separator/>
        <MenuItem x:Name="MenuInstallPython" Header="安裝 Python" IsEnabled="False"/>
        <MenuItem x:Name="MenuInstallOcc" Header="安裝 OCC" IsEnabled="False"/>
      </MenuItem>
    </Menu>

    <!-- 工具列: WrapPanel，小寬度/高縮放時自動換行 -->
    <Border Grid.Row="1" Background="White" BorderBrush="#D8DBE0" BorderThickness="0,0,0,1" Padding="8,8,8,2">
      <WrapPanel>
        <Button x:Name="BtnLoad" Content="載入檔案..." FontWeight="SemiBold"/>
        <ComboBox x:Name="CmbFormat" Width="190" IsEnabled="False"/>
        <Button x:Name="BtnExport" Content="轉檔匯出" IsEnabled="False" FontWeight="SemiBold"/>
        <Button x:Name="BtnOpenOut" Content="開啟輸出位置" IsEnabled="False"/>
        <Button x:Name="BtnZoomIn" Content="放大 (+)"/>
        <Button x:Name="BtnZoomOut" Content="縮小 (-)"/>
        <RadioButton x:Name="ModeShaded" Content="塗彩" GroupName="DisplayMode" VerticalAlignment="Center" Margin="6,0,6,6"/>
        <RadioButton x:Name="ModeShadedEdges" Content="帶邊線塗彩" GroupName="DisplayMode" IsChecked="True" VerticalAlignment="Center" Margin="0,0,6,6"/>
        <RadioButton x:Name="ModeWireframe" Content="線架構" GroupName="DisplayMode" VerticalAlignment="Center" Margin="0,0,6,6"/>
        <Button x:Name="BtnFit" Content="適合視窗 (F)"/>
        <Button x:Name="BtnIso" Content="等角"/>
        <Button x:Name="BtnFront" Content="前視"/>
        <Button x:Name="BtnTop" Content="上視"/>
        <Button x:Name="BtnRight" Content="右視"/>
      </WrapPanel>
    </Border>

    <Grid Grid.Row="2" x:Name="MainGrid">
      <Grid.ColumnDefinitions>
        <ColumnDefinition x:Name="LeftCol" Width="290" MinWidth="0" MaxWidth="420"/>
        <ColumnDefinition x:Name="SplitCol" Width="5"/>
        <ColumnDefinition Width="*" MinWidth="200"/>
      </Grid.ColumnDefinitions>

      <!-- 側欄 -->
      <Grid Grid.Column="0" x:Name="SidePanel" Background="White">
        <Grid.RowDefinitions>
          <RowDefinition Height="*"/>
          <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <ScrollViewer Grid.Row="0" VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="10">
            <TextBlock Text="目前檔案" FontWeight="SemiBold" Margin="0,0,0,4"/>
            <TextBlock x:Name="TxtFileInfo" Text="(尚未載入，可拖放檔案到視窗)" TextWrapping="Wrap" Foreground="#333"/>
            <TextBlock Text="組件 (SLDASM)" FontWeight="SemiBold" Margin="0,12,0,4"/>
            <ListBox x:Name="LstComponents" MinHeight="80" MaxHeight="320"/>
          </StackPanel>
        </ScrollViewer>
        <StackPanel Grid.Row="1" Margin="10,0,10,10">
          <Button x:Name="BtnInstallPython" Content="安裝 Python 3.14" Margin="0" IsEnabled="False"
                  ToolTip="以 winget 安裝 Python 3.14；已安裝 Python 3.10 以上時反灰"/>
          <Button x:Name="BtnInstallOcc" Content="安裝 OCC" Margin="0,6,0,0" IsEnabled="False"
                  ToolTip="在 OpenSW-main 資料夾以 pip 安裝 OpenCASCADE (.[occ])；已安裝時反灰"/>
        </StackPanel>
      </Grid>
      <GridSplitter Grid.Column="1" x:Name="Splitter" Width="5" HorizontalAlignment="Stretch" Background="#D8DBE0"/>

      <!-- 3D 預覽區: 佔滿剩餘空間，隨解析度/縮放自適應 -->
      <Border Grid.Column="2" x:Name="PreviewBorder">
        <Border.Background>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#8795AA" Offset="0"/>
            <GradientStop Color="#C3C8D2" Offset="1"/>
          </LinearGradientBrush>
        </Border.Background>
        <Grid x:Name="PreviewGrid" Background="Transparent">
          <Viewport3D x:Name="Viewport" ClipToBounds="True">
            <Viewport3D.Camera>
              <PerspectiveCamera x:Name="Cam" FieldOfView="45" NearPlaneDistance="0.1" FarPlaneDistance="100000"/>
            </Viewport3D.Camera>
            <ModelVisual3D>
              <ModelVisual3D.Content>
                <Model3DGroup>
                  <AmbientLight Color="#606060"/>
                  <DirectionalLight Color="#FFFFFF" Direction="-0.5,-1,-0.8"/>
                  <DirectionalLight Color="#8899AA" Direction="0.8,0.4,0.6"/>
                </Model3DGroup>
              </ModelVisual3D.Content>
            </ModelVisual3D>
            <ModelVisual3D x:Name="ModelHost"/>
            <ModelVisual3D x:Name="EdgeHost"/>
          </Viewport3D>
          <Image x:Name="ImgPreview" Stretch="Uniform" Visibility="Collapsed" Margin="16"/>
          <TextBlock x:Name="TxtPlaceholder" Text="拖放 .SLDPRT / .SLDASM / .SLDDRW 到此視窗，或按「載入檔案」"
                     HorizontalAlignment="Center" VerticalAlignment="Center"
                     FontSize="16" Foreground="#33404F" TextWrapping="Wrap" TextAlignment="Center" Margin="24"/>
          <TextBlock x:Name="TxtBanner" Visibility="Collapsed"
                     HorizontalAlignment="Center" VerticalAlignment="Top" Margin="12"
                     Background="#E6FFF3CD" Foreground="#664D03" Padding="10,6"
                     TextWrapping="Wrap" TextAlignment="Center" MaxWidth="720"/>
          <TextBlock x:Name="TxtHint" Text="左鍵拖曳: 轉動　滾輪: 縮放　右鍵拖曳: 平移　雙擊: 適合視窗"
                     HorizontalAlignment="Left" VerticalAlignment="Bottom" Margin="10"
                     Foreground="#33404F" Background="#66FFFFFF" Padding="6,2"/>
        </Grid>
      </Border>
    </Grid>

    <TextBlock Grid.Row="3" HorizontalAlignment="Left" VerticalAlignment="Bottom"
               Margin="8,4,8,2" Foreground="#666" TextWrapping="Wrap"
               Text="需求: Python 3.10+、olefile；零件 3D 預覽另需 OpenCASCADE (pip install -e &quot;.[occ]&quot;)。專案檔案不會被修改。"/>
    <GridSplitter Grid.Row="4" Height="5" HorizontalAlignment="Stretch" Background="#D8DBE0"/>
    <TextBox Grid.Row="5" x:Name="TxtLog" IsReadOnly="True" TextWrapping="Wrap"
             VerticalScrollBarVisibility="Auto" FontFamily="Consolas" FontSize="12"
             Background="#FAFAFA" BorderThickness="0"/>

    <Border Grid.Row="6" Background="White" BorderBrush="#D8DBE0" BorderThickness="0,1,0,0" Padding="8,4">
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="180"/>
        </Grid.ColumnDefinitions>
        <TextBlock x:Name="TxtStatus" Text="就緒" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
        <ProgressBar x:Name="Progress" Grid.Column="1" Height="14" IsIndeterminate="True" Visibility="Collapsed"/>
      </Grid>
    </Border>
  </Grid>
</Window>
"@

$reader = [System.Xml.XmlNodeReader]::new($xaml)
$window = [System.Windows.Markup.XamlReader]::Load($reader)

function Get-Ctrl([string]$Name) { $window.FindName($Name) }
$BtnLoad = Get-Ctrl 'BtnLoad'; $BtnExport = Get-Ctrl 'BtnExport'
$BtnOpenOut = Get-Ctrl 'BtnOpenOut'; $CmbFormat = Get-Ctrl 'CmbFormat'
$TxtBanner = Get-Ctrl 'TxtBanner'
$TxtFileInfo = Get-Ctrl 'TxtFileInfo'; $LstComponents = Get-Ctrl 'LstComponents'
$TxtLog = Get-Ctrl 'TxtLog'; $TxtStatus = Get-Ctrl 'TxtStatus'
$Progress = Get-Ctrl 'Progress'; $Viewport = Get-Ctrl 'Viewport'
$Cam = Get-Ctrl 'Cam'; $ModelHost = Get-Ctrl 'ModelHost'
$ImgPreview = Get-Ctrl 'ImgPreview'; $TxtPlaceholder = Get-Ctrl 'TxtPlaceholder'
$TxtHint = Get-Ctrl 'TxtHint'; $PreviewGrid = Get-Ctrl 'PreviewGrid'; $LeftCol = Get-Ctrl 'LeftCol'
$SplitCol = Get-Ctrl 'SplitCol'; $LogRow = Get-Ctrl 'LogRow'
$SidePanel = Get-Ctrl 'SidePanel'; $Splitter = Get-Ctrl 'Splitter'
$EdgeHost = Get-Ctrl 'EdgeHost'; $PreviewBorder = Get-Ctrl 'PreviewBorder'
$MenuExpStep = Get-Ctrl 'MenuExpStep'; $MenuExpParasolid = Get-Ctrl 'MenuExpParasolid'
$MenuExpStepAsm = Get-Ctrl 'MenuExpStepAsm'; $MenuExpStl = Get-Ctrl 'MenuExpStl'
$MenuExpBom = Get-Ctrl 'MenuExpBom'; $MenuExpDxf = Get-Ctrl 'MenuExpDxf'
$MenuExpSvg = Get-Ctrl 'MenuExpSvg'
$MenuProjOrtho = Get-Ctrl 'MenuProjOrtho'; $MenuProjPersp = Get-Ctrl 'MenuProjPersp'
$MenuModeShaded = Get-Ctrl 'MenuModeShaded'
$MenuModeShadedEdges = Get-Ctrl 'MenuModeShadedEdges'
$MenuModeWireframe = Get-Ctrl 'MenuModeWireframe'
$MenuTogglePanel = Get-Ctrl 'MenuTogglePanel'; $MenuToggleLog = Get-Ctrl 'MenuToggleLog'
$BtnInstallPython = Get-Ctrl 'BtnInstallPython'; $BtnInstallOcc = Get-Ctrl 'BtnInstallOcc'
$MenuInstallPython = Get-Ctrl 'MenuInstallPython'; $MenuInstallOcc = Get-Ctrl 'MenuInstallOcc'
$MenuDownloadOpenSw = Get-Ctrl 'MenuDownloadOpenSw'

# Menu 下拉對齊校正: WPF 依系統 MenuDropAlignment 設定決定下拉展開方向,
# 部分系統 (觸控筆/右手模式) 下拉偏左、右緣對齊。先讀取屬性讓 WPF
# 載入快取, 再把快取改為左緣對齊 (僅影響本程序, 不動系統設定);
# 選單開啟時再校正 Popup 位置作為保險。
try {
    [void][System.Windows.SystemParameters]::MenuDropAlignment
    $field = [System.Windows.SystemParameters].GetField('_menuDropAlignment',
        [System.Reflection.BindingFlags]'NonPublic, Static')
    if ($field) { $field.SetValue($null, $false) }
} catch { }
function Find-MenuPopup($Item) {
    $Item.ApplyTemplate()
    $popup = $Item.Template.FindName('PART_Popup', $Item)
    if ($popup -is [System.Windows.Controls.Primitives.Popup]) { return $popup }
    $queue = [System.Collections.Queue]::new()
    $queue.Enqueue($Item)
    while ($queue.Count -gt 0) {
        $node = $queue.Dequeue()
        for ($i = 0; $i -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($node); $i++) {
            $child = [System.Windows.Media.VisualTreeHelper]::GetChild($node, $i)
            if ($child -is [System.Windows.Controls.Primitives.Popup]) { return $child }
            $queue.Enqueue($child)
        }
    }
    return $null
}
function Set-MenuAlignment($Items) {
    foreach ($item in $Items) {
        if ($item -isnot [System.Windows.Controls.MenuItem] -or -not $item.HasItems) { continue }
        $item.Add_SubmenuOpened({
            param($sender, $e)
            if ($e.OriginalSource -ne $sender) { return }
            $popup = Find-MenuPopup $sender
            if (-not $popup) { return }
            $isTop = $sender.Parent -is [System.Windows.Controls.Menu]
            # 延遲到 Menu 完成定位後再校正, 避免被其定位邏輯覆蓋
            $action = [System.Action]{
                try {
                    if ($isTop) {
                        $popup.Placement = [System.Windows.Controls.Primitives.PlacementMode]::Bottom
                        $popup.HorizontalOffset = 0.0
                    } elseif ($popup.Placement -eq [System.Windows.Controls.Primitives.PlacementMode]::Left) {
                        $popup.Placement = [System.Windows.Controls.Primitives.PlacementMode]::Right
                    }
                } catch { }
            }.GetNewClosure()
            [void]$sender.Dispatcher.BeginInvoke($action,
                [System.Windows.Threading.DispatcherPriority]::Background)
        })
        Set-MenuAlignment $item.Items
    }
}
Set-MenuAlignment (Get-Ctrl 'MainMenu').Items
$script:GradientBrush = $PreviewBorder.Background
$script:PerspCam = $Cam
$script:OrthoCam = [System.Windows.Media.Media3D.OrthographicCamera]::new()
$Cam = $script:OrthoCam
$Viewport.Camera = $script:OrthoCam
$script:WireframeBrush = [System.Windows.Media.SolidColorBrush]::new(
    [System.Windows.Media.ColorConverter]::ConvertFromString('#E8EBEF'))

$script:OpenSwFolder = Find-OpenSwFolder
$script:PythonCommand = 'py -3'

# 2D 後備預覽圖的縮放/平移 (RenderTransform，不影響版面)
$script:ImgScale = [System.Windows.Media.ScaleTransform]::new(1, 1)
$script:ImgTranslate = [System.Windows.Media.TranslateTransform]::new(0, 0)
$imgTransform = [System.Windows.Media.TransformGroup]::new()
$imgTransform.Children.Add($script:ImgScale)
$imgTransform.Children.Add($script:ImgTranslate)
$ImgPreview.RenderTransform = $imgTransform
$ImgPreview.RenderTransformOrigin = [System.Windows.Point]::new(0.5, 0.5)
function Reset-ImageView {
    $script:ImgScale.ScaleX = 1; $script:ImgScale.ScaleY = 1
    $script:ImgTranslate.X = 0; $script:ImgTranslate.Y = 0
}
function Zoom-Step([double]$Factor) {
    if ($script:PreviewKind -eq 'image') {
        $newScale = [Math]::Max(0.2, [Math]::Min(20, $script:ImgScale.ScaleX * $Factor))
        $script:ImgScale.ScaleX = $newScale; $script:ImgScale.ScaleY = $newScale
        $ImgPreview.InvalidateVisual()
        Set-Status ("預覽縮放 {0:P0}" -f $newScale)
    } elseif ($script:PreviewKind -eq 'mesh') {
        if ($script:Projection -eq 'ortho') {
            $script:OrthoWidth = [Math]::Max($script:Radius * 0.05,
                                 [Math]::Min($script:Radius * 200, $script:OrthoWidth / $Factor))
        } else {
            $script:Distance = [Math]::Max($script:Radius * 0.05,
                                [Math]::Min($script:Radius * 60, $script:Distance / $Factor))
        }
        Update-Camera
    }
}

function Write-Log([string]$Text) {
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $Text
    $TxtLog.AppendText($line + [Environment]::NewLine)
    $TxtLog.ScrollToEnd()
}
function Set-Status([string]$Text) { $TxtStatus.Text = $Text }

# 安裝按鈕/選單狀態: 環境檢查完成前反灰; Python 未安裝或低於 3.10 時可安裝
# (已符合 3.10 以上即反灰), OCC 未安裝且已有 Python 與正確專案資料夾時可安裝。
# 工作進行中 (載入/轉檔/安裝/下載) 一律反灰, 結束後依檢查結果恢復。
$script:EnvChecked = $false
$script:PythonVersion = $null
$script:OcpInstalled = $false
function Test-PythonAtLeast310([string]$Version) {
    if ($Version -match '^(\d+)\.(\d+)') {
        return ([int]$Matches[1] -gt 3 -or ([int]$Matches[1] -eq 3 -and [int]$Matches[2] -ge 10))
    }
    return $false
}
function Update-InstallButtons {
    $idle = $script:EnvChecked -and (-not $script:Busy)
    $pythonOk = $idle -and (-not (Test-PythonAtLeast310 $script:PythonVersion))
    $occOk = $idle -and (-not $script:OcpInstalled) -and [bool]$script:PythonVersion -and `
        (Test-Path (Join-Path $script:OpenSwFolder 'pyproject.toml'))
    $BtnInstallPython.IsEnabled = [bool]$pythonOk
    $MenuInstallPython.IsEnabled = [bool]$pythonOk
    $BtnInstallOcc.IsEnabled = [bool]$occOk
    $MenuInstallOcc.IsEnabled = [bool]$occOk
    $MenuDownloadOpenSw.IsEnabled = -not $script:Busy
}

function Quote-Arg([string]$Arg) {
    if ($Arg -match '[\s"]') { return '"' + ($Arg -replace '"', '\"') + '"' }
    return $Arg
}

function Set-Busy([bool]$Busy, [string]$Label) {
    $script:Busy = $Busy
    $Progress.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $BtnLoad.IsEnabled = -not $Busy
    $BtnExport.IsEnabled = (-not $Busy) -and ($null -ne $script:CurrentFile)
    Update-InstallButtons
    if ($Label) { Set-Status $Label }
}

# 非同步執行 bridge: 輸出導向暫存檔，DispatcherTimer 輪詢完成，UI 不凍結。
$script:Timer = [System.Windows.Threading.DispatcherTimer]::new()
$script:Timer.Interval = [TimeSpan]::FromMilliseconds(200)
$script:Timer.Add_Tick({
    $job = $script:Job
    if ($null -eq $job -or -not $job.Process.HasExited) { return }
    $script:Timer.Stop()
    $script:Job = $null
    try {
        $stdout = if (Test-Path $job.OutFile) { Get-Content $job.OutFile -Raw -Encoding UTF8 } else { '' }
        $stderr = if (Test-Path $job.ErrFile) { Get-Content $job.ErrFile -Raw -Encoding UTF8 } else { '' }
        if ($stderr -and $stderr.Trim()) { Write-Log ("bridge stderr: " + $stderr.Trim()) }
        $jsonLine = @($stdout -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -Last 1
        if (-not $jsonLine) { throw "bridge 沒有輸出 (exit $($job.Process.ExitCode))" }
        $result = $jsonLine | ConvertFrom-Json
        if (-not $result.ok) { throw $result.error }
        & $job.OnDone $result
    } catch {
        $errMsg = $_.Exception.Message
        Write-Log ("錯誤: " + $errMsg)
        if ($job.OnError) { & $job.OnError $errMsg } else { Set-Status '發生錯誤，詳見紀錄' }
    } finally {
        Remove-Item $job.OutFile, $job.ErrFile -Force -ErrorAction SilentlyContinue
        Set-Busy $false
    }
})

function Start-Bridge([string[]]$BridgeArgs, [scriptblock]$OnDone, [string]$Label, [scriptblock]$OnError = $null) {
    if ($script:Busy) { Write-Log '已有工作進行中，請稍候'; return }
    if (-not (Test-Path $script:Bridge)) {
        Write-Log "找不到 opensw_bridge.py (應與本腳本同資料夾): $script:Bridge"
        return
    }
    $pyParts = @($script:PythonCommand -split '\s+')
    $pyExe = $pyParts[0]
    $pyPrefix = @()
    if ($pyParts.Count -gt 1) { $pyPrefix = $pyParts[1..($pyParts.Count - 1)] }
    $allArgs = @($pyPrefix) + @($script:Bridge) + $BridgeArgs
    $argString = ($allArgs | ForEach-Object { Quote-Arg $_ }) -join ' '
    $stamp = [Guid]::NewGuid().ToString('N')
    $outFile = Join-Path $env:TEMP "opensw-gui-$stamp.out"
    $errFile = Join-Path $env:TEMP "opensw-gui-$stamp.err"
    try {
        $proc = Start-Process -FilePath $pyExe -ArgumentList $argString -NoNewWindow -PassThru `
            -RedirectStandardOutput $outFile -RedirectStandardError $errFile
    } catch {
        $launchMsg = $_.Exception.Message
        Write-Log "無法啟動 Python ($pyExe): $launchMsg。請確認已安裝 Python 3.10+ 並在 PATH 中，Python 指令固定為 py -3。"
        if ($OnError) { & $OnError $launchMsg }
        return
    }
    $script:Job = @{ Process = $proc; OutFile = $outFile; ErrFile = $errFile; OnDone = $OnDone; OnError = $OnError }
    Set-Busy $true $Label
    Write-Log $Label
    $script:Timer.Start()
}

function Get-Aspect {
    $w = $PreviewGrid.ActualWidth; $h = $PreviewGrid.ActualHeight
    if ($w -gt 0 -and $h -gt 0) { return $w / $h }
    return 1.6
}
function Update-Camera {
    $yawR = $script:Yaw * [Math]::PI / 180
    $pitchR = $script:Pitch * [Math]::PI / 180
    # 正交投影與相機距離無關, 拉遠避免近裁切面切到模型
    $d = if ($script:Projection -eq 'ortho') {
        [Math]::Max($script:Distance, $script:Radius * 6)
    } else { $script:Distance }
    $pos = [System.Windows.Media.Media3D.Point3D]::new(
        $script:Target.X + $d * [Math]::Cos($pitchR) * [Math]::Sin($yawR),
        $script:Target.Y + $d * [Math]::Sin($pitchR),
        $script:Target.Z + $d * [Math]::Cos($pitchR) * [Math]::Cos($yawR))
    $look = $script:Target - $pos
    $up = [System.Windows.Media.Media3D.Vector3D]::new(
        -[Math]::Sin($pitchR) * [Math]::Sin($yawR),
        [Math]::Cos($pitchR),
        -[Math]::Sin($pitchR) * [Math]::Cos($yawR))
    foreach ($cam in @($script:PerspCam, $script:OrthoCam)) {
        $cam.Position = $pos
        $cam.LookDirection = $look
        $cam.UpDirection = $up
    }
    $script:PerspCam.NearPlaneDistance = [Math]::Max(0.01, $d / 1000)
    $script:PerspCam.FarPlaneDistance = [Math]::Max(1000, $d * 100)
    $script:OrthoCam.Width = $script:OrthoWidth
    $script:OrthoCam.NearPlaneDistance = [Math]::Max(0.01, $d - $script:Radius * 3)
    $script:OrthoCam.FarPlaneDistance = $d + $script:Radius * 10
}
function Set-Projection([string]$Projection) {
    if ($Projection -eq $script:Projection) { return }
    # 換算保持模型在畫面上的大小不變
    $aspect = Get-Aspect
    $tanHalf = [Math]::Tan(22.5 * [Math]::PI / 180)
    if ($Projection -eq 'ortho') {
        $script:OrthoWidth = 2 * $script:Distance * $tanHalf * $aspect
        $script:Projection = 'ortho'
        $script:Cam = $script:OrthoCam
    } else {
        $script:Distance = ($script:OrthoWidth / $aspect) / (2 * $tanHalf)
        $script:Projection = 'persp'
        $script:Cam = $script:PerspCam
    }
    $Viewport.Camera = $script:Cam
    Update-Camera
    Set-Status $(if ($script:Projection -eq 'ortho') { '無透視 (正交投影)' } else { '透視投影' })
}
function Apply-DisplayMode {
    if ($script:PreviewKind -ne 'mesh') { return }
    switch ($script:DisplayMode) {
        'shaded' {
            $ModelHost.Content = $script:ShadedGroup
            $EdgeHost.Content = $null
            $PreviewBorder.Background = $script:GradientBrush
        }
        'shaded-edges' {
            $ModelHost.Content = $script:ShadedGroup
            $EdgeHost.Content = $script:EdgeModel
            $PreviewBorder.Background = $script:GradientBrush
        }
        'wireframe' {
            # 背景同色遮擋體擋住後方邊線, 只剩可見輪廓
            $ModelHost.Content = $script:OccluderGroup
            $EdgeHost.Content = $script:EdgeModel
            $PreviewBorder.Background = $script:WireframeBrush
        }
    }
}
function Fit-View {
    if ($script:PreviewKind -eq 'image') { Reset-ImageView; return }
    $aspect = Get-Aspect
    $tanHalf = [Math]::Tan(22.5 * [Math]::PI / 180)
    if ($script:Bounds) {
        # 以包圍盒在目前視角的投影尺寸計算, 長扁模型不再被包圍球
        # 半徑高估而縮得太小 (正交投影尤其明顯)。
        $yawR = $script:Yaw * [Math]::PI / 180
        $pitchR = $script:Pitch * [Math]::PI / 180
        $fwd = [System.Windows.Media.Media3D.Vector3D]::new(
            -[Math]::Cos($pitchR) * [Math]::Sin($yawR),
            -[Math]::Sin($pitchR),
            -[Math]::Cos($pitchR) * [Math]::Cos($yawR))
        $up = [System.Windows.Media.Media3D.Vector3D]::new(
            -[Math]::Sin($pitchR) * [Math]::Sin($yawR),
            [Math]::Cos($pitchR),
            -[Math]::Sin($pitchR) * [Math]::Cos($yawR))
        $right = [System.Windows.Media.Media3D.Vector3D]::CrossProduct($fwd, $up)
        $b = $script:Bounds
        $minX = [double]::MaxValue; $maxX = [double]::MinValue
        $minY = [double]::MaxValue; $maxY = [double]::MinValue
        $minD = [double]::MaxValue; $maxD = [double]::MinValue
        foreach ($cx in $b[0], $b[3]) { foreach ($cy in $b[1], $b[4]) { foreach ($cz in $b[2], $b[5]) {
            $c = [System.Windows.Media.Media3D.Vector3D]::new($cx, $cy, $cz)
            $px = [System.Windows.Media.Media3D.Vector3D]::DotProduct($c, $right)
            $py = [System.Windows.Media.Media3D.Vector3D]::DotProduct($c, $up)
            $pd = -[System.Windows.Media.Media3D.Vector3D]::DotProduct($c, $fwd)
            if ($px -lt $minX) { $minX = $px }; if ($px -gt $maxX) { $maxX = $px }
            if ($py -lt $minY) { $minY = $py }; if ($py -gt $maxY) { $maxY = $py }
            if ($pd -lt $minD) { $minD = $pd }; if ($pd -gt $maxD) { $maxD = $pd }
        } } }
        $projW = [Math]::Max(0.001, $maxX - $minX)
        $projH = [Math]::Max(0.001, $maxY - $minY)
        $margin = 1.06
        $script:Target = [System.Windows.Media.Media3D.Point3D]::new(0, 0, 0) +
            $right * (($minX + $maxX) / 2) + $up * (($minY + $maxY) / 2)
        $script:OrthoWidth = [Math]::Max($projW, $projH * $aspect) * $margin
        $script:Distance = [Math]::Max($projH / 2 / $tanHalf,
            $projW / 2 / ($tanHalf * $aspect)) * $margin + ($maxD - $minD) / 2
    } else {
        $script:Target = [System.Windows.Media.Media3D.Point3D]::new(0, 0, 0)
        $script:Distance = $script:Radius / ($tanHalf * [Math]::Min(1.0, $aspect)) * 1.15
        $script:OrthoWidth = 2.3 * $script:Radius * [Math]::Max(1.0, $aspect)
    }
    Update-Camera
}
function Set-View([double]$Yaw, [double]$Pitch) {
    $script:Yaw = $Yaw; $script:Pitch = $Pitch; Update-Camera
}

$palette = @('#8FA8C8', '#C8A88F', '#9FC89F', '#C89FB8', '#A8C8C0', '#C8C08F', '#9F9FC8', '#C88F8F')
function Show-Mesh($Result) {
    $script:PreviewKind = 'mesh'
    $TxtBanner.Visibility = 'Collapsed'
    $TxtHint.Text = '左鍵拖曳: 轉動　滾輪: 縮放　右鍵拖曳: 平移　雙擊: 適合視窗'
    $view = $Result.view
    $bytes = [Convert]::FromBase64String($view.sommets)
    $faces = @($view.faces)
    $counts = [int[]]::new($faces.Count)
    $colors = [string[]]::new($faces.Count)
    for ($i = 0; $i -lt $faces.Count; $i++) {
        $counts[$i] = [int]$faces[$i].triangles
        if ($faces[$i].PSObject.Properties['couleur'] -and $faces[$i].couleur) {
            $c = @($faces[$i].couleur)
            $colors[$i] = '#{0:X2}{1:X2}{2:X2}' -f `
                [int]([Math]::Min(1, [double]$c[0]) * 255), `
                [int]([Math]::Min(1, [double]$c[1]) * 255), `
                [int]([Math]::Min(1, [double]$c[2]) * 255)
        } else {
            $body = if ($faces[$i].PSObject.Properties['corps']) { [int]$faces[$i].corps } else { 1 }
            $colors[$i] = $palette[($body - 1) % $palette.Count]
        }
    }
    $script:ShadedGroup = [OpenSwGui.MeshBuilder]::Build($bytes, $counts, $colors)
    $script:OccluderGroup = [OpenSwGui.MeshBuilder]::BuildFlat($bytes, '#E8EBEF')
    $script:Radius = [Math]::Max(0.001, [double]$view.rayon)
    $script:Bounds = [OpenSwGui.MeshBuilder]::Bounds($bytes)
    $script:EdgeModel = $null
    if ($view.PSObject.Properties['edges'] -and $view.edges -and $view.edges.count -gt 0) {
        $segBytes = [Convert]::FromBase64String($view.edges.segments)
        $halfWidth = $script:Radius * 0.0022
        $script:EdgeModel = [OpenSwGui.MeshBuilder]::BuildEdges($segBytes, $halfWidth, '#20242A')
        Write-Log ("模型邊線: {0} 段 ({1}){2}" -f $view.edges.count, $view.edges.source,
            $(if ($view.edges.truncated) { ' [已截斷]' } else { '' }))
    } else {
        Write-Log '模型邊線: 無 (僅塗彩)'
    }
    if ($view.PSObject.Properties['edges_warning'] -and $view.edges_warning) {
        Write-Log ("邊線注意: " + $view.edges_warning)
    }
    Apply-DisplayMode
    $ImgPreview.Visibility = 'Collapsed'
    $Viewport.Visibility = 'Visible'
    $TxtPlaceholder.Visibility = 'Collapsed'
    Set-View 35 25
    Fit-View
    $triTotal = ($counts | Measure-Object -Sum).Sum
    Write-Log ("3D 預覽就緒: {0} 面 / {1} 三角形 / 半徑 {2:N1} mm ({3})" -f $faces.Count, $triTotal, $script:Radius, $Result.source)
    Set-Status '預覽就緒'
}

function Show-Image($Result) {
    $script:PreviewKind = 'image'
    Reset-ImageView
    $TxtHint.Text = '2D 預覽圖: 左鍵拖曳平移　滾輪縮放　雙擊還原'
    $ext = if ($script:CurrentFile) { [System.IO.Path]::GetExtension($script:CurrentFile).ToLower() } else { '' }
    if ($ext -eq '.sldprt') {
        $TxtBanner.Text = '目前顯示的是檔案內存的 2D 預覽圖，不是 3D 模型，所以不能轉動。' +
            '零件 3D 預覽需要 OpenCASCADE: 在 OpenSW 資料夾執行 pip install -e ".[occ]" 後重新載入檔案。'
        $TxtBanner.Visibility = 'Visible'
    } elseif ($Result.warning) {
        $TxtBanner.Text = $Result.warning
        $TxtBanner.Visibility = 'Visible'
    } else {
        $TxtBanner.Visibility = 'Collapsed'
    }
    $ModelHost.Content = $null
    $EdgeHost.Content = $null
    $script:ShadedGroup = $null; $script:OccluderGroup = $null; $script:EdgeModel = $null
    $PreviewBorder.Background = $script:GradientBrush
    if ($Result.png_base64) {
        $ms = [System.IO.MemoryStream]::new([Convert]::FromBase64String($Result.png_base64))
        $bmp = [System.Windows.Media.Imaging.BitmapImage]::new()
        $bmp.BeginInit()
        $bmp.CacheOption = 'OnLoad'
        $bmp.StreamSource = $ms
        $bmp.EndInit()
        $bmp.Freeze()
        $ImgPreview.Source = $bmp
        $ImgPreview.Visibility = 'Visible'
        $Viewport.Visibility = 'Collapsed'
        $TxtPlaceholder.Visibility = 'Collapsed'
    } else {
        $ImgPreview.Visibility = 'Collapsed'
        $TxtPlaceholder.Text = '此檔案沒有可顯示的預覽圖；仍可轉檔匯出。'
        $TxtPlaceholder.Visibility = 'Visible'
    }
    Write-Log ("預覽: " + $Result.source)
    Set-Status '預覽就緒 (2D 圖)'
}

function Set-Formats([string]$Ext) {
    $CmbFormat.Items.Clear()
    $defs = switch ($Ext) {
        '.sldprt' { @(
            @('STEP (.STEP)', 'step', '.STEP'),
            @('Parasolid (.x_t)', 'parasolid', '.x_t'),
            @('草圖 STEP (.step)', 'sketches-step', '.sketches.step')) }
        '.sldasm' { @(
            @('STEP 精確組立 (.STEP)', 'step', '.STEP'),
            @('STL 顯示網格 (.stl)', 'stl', '.stl'),
            @('BOM 清單 (.csv)', 'bom-csv', '.csv')) }
        '.slddrw' {
            $e = if ($script:SheetCount -gt 1) { '.zip' } else { '.dxf' }
            $s = if ($script:SheetCount -gt 1) { '.zip' } else { '.svg' }
            @(@("DXF R12 ($e)", 'dxf', $e), @("SVG ($s)", 'svg', $s)) }
        default { @() }
    }
    foreach ($d in $defs) {
        $item = [System.Windows.Controls.ComboBoxItem]::new()
        $item.Content = $d[0]
        $item.Tag = "$($d[1])|$($d[2])"
        [void]$CmbFormat.Items.Add($item)
    }
    if ($CmbFormat.Items.Count -gt 0) { $CmbFormat.SelectedIndex = 0 }
    $CmbFormat.IsEnabled = $CmbFormat.Items.Count -gt 0
    $BtnExport.IsEnabled = $CmbFormat.Items.Count -gt 0
    $MenuExpStep.IsEnabled = $Ext -eq '.sldprt'
    $MenuExpParasolid.IsEnabled = $Ext -eq '.sldprt'
    $MenuExpStepAsm.IsEnabled = $Ext -eq '.sldasm'
    $MenuExpStl.IsEnabled = $Ext -eq '.sldasm'
    $MenuExpBom.IsEnabled = $Ext -eq '.sldasm'
    $MenuExpDxf.IsEnabled = $Ext -eq '.slddrw'
    $MenuExpSvg.IsEnabled = $Ext -eq '.slddrw'
    $MenuExpDxf.Header = if ($script:SheetCount -gt 1) { 'DXF R12 (.zip)' } else { 'DXF R12 (.dxf)' }
    $MenuExpSvg.Header = if ($script:SheetCount -gt 1) { 'SVG (.zip)' } else { 'SVG (.svg)' }
}

function Load-Files([string[]]$Paths) {
    $supported = @($Paths | Where-Object { $_ -match '\.(sldprt|sldasm|slddrw)$' })
    if ($supported.Count -eq 0) {
        Write-Log '不支援的檔案類型，請選 .SLDPRT / .SLDASM / .SLDDRW'
        return
    }
    # 多選時: 有組立檔就以組立為主、其餘零件當參考件；否則第一個為主。
    $asm = $supported | Where-Object { $_ -match '\.sldasm$' } | Select-Object -First 1
    $main = if ($asm -and $supported.Count -gt 1) { $asm } else { $supported[0] }
    $script:CurrentFile = $main
    $script:ExtraParts = @($supported | Where-Object { $_ -ne $main })
    $script:SheetCount = 0
    $info = Get-Item $main
    $TxtFileInfo.Text = "{0}`n{1:N1} MB`n{2}" -f $info.Name, ($info.Length / 1MB), $info.DirectoryName
    if ($script:ExtraParts.Count -gt 0) {
        $TxtFileInfo.Text += "`n參考零件: $($script:ExtraParts.Count) 個"
    }
    $LstComponents.Items.Clear()
    Set-Formats ([System.IO.Path]::GetExtension($main).ToLower())
    $bridgeArgs = @('preview', '--opensw', $script:OpenSwFolder, '--input', $main)
    if ($script:ExtraParts.Count -gt 0) { $bridgeArgs += '--parts'; $bridgeArgs += $script:ExtraParts }
    Start-Bridge $bridgeArgs {
        param($result)
        if ($result.warning) { Write-Log ("注意: " + $result.warning) }
        if ($result.PSObject.Properties['components'] -and $result.components) {
            foreach ($c in @($result.components)) {
                $state = if ($c.suppressed) { ' [抑制]' } elseif ($c.hidden) { ' [隱藏]' } else { '' }
                [void]$LstComponents.Items.Add("$($c.name)  ($($c.file))$state")
            }
        }
        if ($result.PSObject.Properties['sheets'] -and $result.sheets) {
            $script:SheetCount = @($result.sheets).Count
            Set-Formats ([System.IO.Path]::GetExtension($script:CurrentFile).ToLower())
            foreach ($s in @($result.sheets)) {
                [void]$LstComponents.Items.Add("圖頁: $($s.name) ($($s.elements) 元素)")
                foreach ($v in @($s.views)) {
                    [void]$LstComponents.Items.Add("  視圖 $($v.name): 模式 $($v.mode), 模型邊線 $($v.edges) 條")
                    Write-Log ("視圖 {0}: 模式 {1}, 模型邊線 {2} 條, 陰影面 {3}" -f $v.name, $v.mode, $v.edges, $v.shaded_faces)
                    if ($v.edges -eq 0) {
                        Write-Log '注意: 此視圖讀到的模型邊線為 0，匯出 DXF/SVG 將只有標註等圖頁元素'
                    }
                }
            }
        }
        if ($result.PSObject.Properties['not_read'] -and $result.not_read) {
            foreach ($p in $result.not_read.PSObject.Properties) {
                Write-Log ("未讀取: {0} x{1}" -f $p.Name, $p.Value)
            }
        }
        if ($result.kind -eq 'mesh') { Show-Mesh $result } else { Show-Image $result }
    } "載入並預覽: $(Split-Path $main -Leaf)"
}

# --- 事件 ---
function Invoke-LoadDialog {
    $dlg = [Microsoft.Win32.OpenFileDialog]::new()
    $dlg.Filter = 'SolidWorks 檔案 (*.SLDPRT;*.SLDASM;*.SLDDRW)|*.SLDPRT;*.SLDASM;*.SLDDRW|所有檔案 (*.*)|*.*'
    $dlg.Multiselect = $true
    $dlg.Title = '載入檔案 (組立可連同零件一起選)'
    if ($dlg.ShowDialog($window)) { Load-Files @($dlg.FileNames) }
}
$BtnLoad.Add_Click({ Invoke-LoadDialog })
(Get-Ctrl 'MenuLoad').Add_Click({ Invoke-LoadDialog })

$window.Add_Drop({
    param($sender, $e)
    if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
        Load-Files @($e.Data.GetData([System.Windows.DataFormats]::FileDrop))
    }
})
$window.Add_DragOver({
    param($sender, $e)
    $e.Effects = [System.Windows.DragDropEffects]::Copy
    $e.Handled = $true
})

function Invoke-Export([string]$Fmt, [string]$Ext) {
    if (-not $script:CurrentFile) { return }
    $dlg = [Microsoft.Win32.SaveFileDialog]::new()
    $dlg.FileName = [System.IO.Path]::GetFileNameWithoutExtension($script:CurrentFile) + $Ext
    $dlg.InitialDirectory = Split-Path $script:CurrentFile -Parent
    $dlg.Filter = "匯出檔案 (*$Ext)|*$Ext|所有檔案 (*.*)|*.*"
    $dlg.Title = '轉檔匯出'
    if (-not $dlg.ShowDialog($window)) { return }
    $out = $dlg.FileName
    $bridgeArgs = @('export', '--opensw', $script:OpenSwFolder, '--input', $script:CurrentFile,
              '--format', $Fmt, '--out', $out)
    if ($script:ExtraParts.Count -gt 0) { $bridgeArgs += '--parts'; $bridgeArgs += $script:ExtraParts }
    Start-Bridge $bridgeArgs {
        param($result)
        $script:LastOutput = $result.out
        $BtnOpenOut.IsEnabled = $true
        Write-Log ("匯出完成: {0} ({1:N1} KB) {2}" -f $result.out, ($result.bytes / 1KB), $result.detail)
        Set-Status '匯出完成'
    } "轉檔匯出 ($Fmt): $(Split-Path $out -Leaf)"
}
$BtnExport.Add_Click({
    if (-not $CmbFormat.SelectedItem) { return }
    $fmt, $ext = $CmbFormat.SelectedItem.Tag -split '\|'
    Invoke-Export $fmt $ext
})
$MenuExpStep.Add_Click({ Invoke-Export 'step' '.step' })
$MenuExpParasolid.Add_Click({ Invoke-Export 'parasolid' '.x_t' })
$MenuExpStepAsm.Add_Click({ Invoke-Export 'step' '.step' })
$MenuExpStl.Add_Click({ Invoke-Export 'stl' '.stl' })
$MenuExpBom.Add_Click({ Invoke-Export 'bom-csv' '.csv' })
$MenuExpDxf.Add_Click({ Invoke-Export 'dxf' $(if ($script:SheetCount -gt 1) { '.zip' } else { '.dxf' }) })
$MenuExpSvg.Add_Click({ Invoke-Export 'svg' $(if ($script:SheetCount -gt 1) { '.zip' } else { '.svg' }) })

$BtnOpenOut.Add_Click({
    if ($script:LastOutput -and (Test-Path $script:LastOutput)) {
        Start-Process explorer.exe -ArgumentList "/select,`"$script:LastOutput`""
    }
})

# 安裝在獨立主控台視窗執行, 進度與錯誤直接可見; 視窗關閉後自動重新檢查環境,
# 以檢查結果決定按鈕啟用/反灰 (不以安裝指令的結束碼為準)。
$script:InstallProc = $null
$script:InstallLabel = ''
$script:InstallTimer = [System.Windows.Threading.DispatcherTimer]::new()
$script:InstallTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$script:InstallTimer.Add_Tick({
    if ($null -eq $script:InstallProc -or -not $script:InstallProc.HasExited) { return }
    $script:InstallTimer.Stop()
    $script:InstallProc = $null
    Set-Busy $false
    Write-Log "$script:InstallLabel 視窗已關閉，重新檢查環境"
    Invoke-EnvCheck
})
function Start-Install([string]$Label, [string]$Command, [string]$WorkDir) {
    if ($script:Busy) { Write-Log '已有工作進行中，請稍候'; return }
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = "/c title OpenSW $Label & $Command & echo. & echo Done. Press any key to close this window; the GUI will re-check the environment. & pause >nul"
    $psi.UseShellExecute = $true
    if ($WorkDir -and (Test-Path $WorkDir)) { $psi.WorkingDirectory = $WorkDir }
    try { $script:InstallProc = [System.Diagnostics.Process]::Start($psi) }
    catch {
        Write-Log "無法啟動安裝視窗: $($_.Exception.Message)"
        Set-Status "$Label 啟動失敗，詳見紀錄"
        return
    }
    $script:InstallLabel = $Label
    Set-Busy $true "$Label 中... (完成後在安裝視窗按任意鍵關閉)"
    Write-Log "$Label : $Command"
    $script:InstallTimer.Start()
}
function Install-Python {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Write-Log '找不到 winget，請先安裝 winget (App Installer)，或手動安裝 Python 3.14'
        Set-Status '找不到 winget，無法自動安裝 Python'
        return
    }
    if ($script:PythonVersion -and $script:OcpInstalled) {
        $answer = [System.Windows.MessageBox]::Show($window,
            "目前 Python $script:PythonVersion 已安裝 OCC。`n安裝 Python 3.14 後，py -3 會改用 3.14，olefile 與 OCC 需在 3.14 重新安裝 (GUI 檢查後會啟用「安裝 OCC」)。`n`n確定要安裝 Python 3.14 嗎?",
            '安裝 Python 3.14', 'YesNo', 'Question')
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) {
            Write-Log '已取消安裝 Python 3.14'
            return
        }
    }
    Start-Install '安裝 Python 3.14' 'winget install --id Python.Python.3.14 --source winget -e --accept-package-agreements --accept-source-agreements' $script:Root
}
function Install-Occ {
    if (-not (Test-Path (Join-Path $script:OpenSwFolder 'pyproject.toml'))) {
        Write-Log "OpenSW 資料夾不正確 (找不到 pyproject.toml): $script:OpenSwFolder。請先由「設定」選單指定專案資料夾"
        Set-Status 'OpenSW 資料夾不正確，無法安裝 OCC'
        return
    }
    Write-Log '安裝 OCC 會下載 cadquery-ocp (檔案較大)，同時安裝 olefile，請耐心等候安裝視窗完成'
    Start-Install '安裝 OCC' 'py -3 -m pip install -e ".[occ]"' $script:OpenSwFolder
}
# 下載/更新 OpenSW 專案: 背景 Job 下載 main.zip 到暫存、解壓、驗證並修剪
# (只留 src/tools/pyproject.toml/LICENSE/NOTICE), 主執行緒再備份換版到
# 腳本目錄 OpenSW-main; zip 與暫存資料夾成功或失敗都自動刪除,
# 失敗時現有專案不動。目標若是 git checkout 則中止, 不覆蓋。
$script:DownloadJob = $null
$script:DownloadZip = $null
$script:DownloadStage = $null
$script:DownloadTimer = [System.Windows.Threading.DispatcherTimer]::new()
$script:DownloadTimer.Interval = [TimeSpan]::FromMilliseconds(500)
function Clear-DownloadTemp {
    if ($script:DownloadZip) {
        Remove-Item $script:DownloadZip -Force -ErrorAction SilentlyContinue
        $script:DownloadZip = $null
    }
    if ($script:DownloadStage) {
        Remove-Item $script:DownloadStage -Recurse -Force -ErrorAction SilentlyContinue
        $script:DownloadStage = $null
    }
    if ($script:DownloadJob) {
        Remove-Job $script:DownloadJob -Force -ErrorAction SilentlyContinue
        $script:DownloadJob = $null
    }
}
$script:DownloadTimer.Add_Tick({
    $job = $script:DownloadJob
    if ($null -eq $job -or $job.State -eq 'Running' -or $job.State -eq 'NotStarted') { return }
    $script:DownloadTimer.Stop()
    $target = Join-Path $script:Root 'OpenSW-main'
    $extracted = Join-Path $script:DownloadStage 'OpenSW-main'
    $errMsg = $null
    try {
        $out = Receive-Job $job -ErrorAction Stop
        if (@($out) -notcontains 'OK') { throw '下載工作未回報成功' }
    } catch { $errMsg = $_.Exception.Message }
    if ($errMsg) {
        Write-Log "下載/更新 OpenSW 專案失敗: $errMsg (現有專案未更動)"
        Set-Status '下載 OpenSW 專案失敗，詳見紀錄'
        Clear-DownloadTemp
        Set-Busy $false
        return
    }
    $backup = $null
    try {
        if (Test-Path $target) {
            $backup = Join-Path $script:Root ('OpenSW-main.bak-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
            if (Test-Path $backup) { $backup = $backup + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 6) }
            Rename-Item -LiteralPath $target -NewName (Split-Path $backup -Leaf) -ErrorAction Stop
        }
        Move-Item -LiteralPath $extracted -Destination $target -ErrorAction Stop
    } catch {
        $swapMsg = $_.Exception.Message
        if ($backup -and (Test-Path $backup) -and -not (Test-Path $target)) {
            try { Rename-Item -LiteralPath $backup -NewName 'OpenSW-main' -ErrorAction Stop; $backup = $null } catch { }
        }
        Write-Log "換版失敗: $swapMsg"
        Set-Status 'OpenSW 專案換版失敗，詳見紀錄'
        Clear-DownloadTemp
        Set-Busy $false
        return
    }
    $script:OpenSwFolder = $target
    Write-Log "OpenSW 專案已下載/更新至: $target (保留 src/tools/pyproject.toml/LICENSE/NOTICE)"
    if ($backup) { Write-Log "舊版已備份為: $backup (確認新版正常後可自行刪除)" }
    Clear-DownloadTemp
    Set-Busy $false
    Invoke-EnvCheck
})
function Invoke-DownloadOpenSw {
    if ($script:Busy) { Write-Log '已有工作進行中，請稍候'; return }
    $target = Join-Path $script:Root 'OpenSW-main'
    if ((Test-Path $target) -and -not (Test-Path $target -PathType Container)) {
        Write-Log "目標路徑已存在且不是資料夾，中止下載: $target"
        Set-Status 'OpenSW-main 路徑衝突，詳見紀錄'
        return
    }
    if (Test-Path (Join-Path $target '.git')) {
        Write-Log "目標是 git checkout，中止覆蓋: $target。請改用 git pull 更新，或先自行搬移該資料夾"
        Set-Status 'OpenSW-main 是 git checkout，未覆蓋'
        return
    }
    $probe = Join-Path $script:Root ('.opensw-write-test-' + [Guid]::NewGuid().ToString('N'))
    try {
        [System.IO.File]::WriteAllText($probe, 'test')
        Remove-Item $probe -Force -ErrorAction Stop
    } catch {
        Write-Log "腳本目錄不可寫，無法下載專案到: $script:Root。請把 GUI 資料夾搬到可寫位置後再試"
        Set-Status '腳本目錄不可寫，無法下載 OpenSW 專案'
        return
    }
    $note = if (Test-Path $target) { '現有 OpenSW-main 會先改名備份 (OpenSW-main.bak-時間)，不直接刪除。' }
            else { '目前尚無 OpenSW-main 資料夾，將直接建立。' }
    $answer = [System.Windows.MessageBox]::Show($window,
        "從 GitHub 下載 cehaho/OpenSW 最新 main 並安裝到:`n$target`n`n只保留 src、tools、pyproject.toml、LICENSE、NOTICE，其餘項目移除；下載的 zip 會自動刪除。`n$note`n`n確定要下載嗎?",
        '下載/更新 OpenSW 專案', 'YesNo', 'Question')
    if ($answer -ne [System.Windows.MessageBoxResult]::Yes) {
        Write-Log '已取消下載 OpenSW 專案'
        return
    }
    $stamp = [Guid]::NewGuid().ToString('N')
    $script:DownloadZip = Join-Path $env:TEMP "OpenSW-main-$stamp.zip"
    $script:DownloadStage = Join-Path $env:TEMP "OpenSW-stage-$stamp"
    $url = 'https://github.com/cehaho/OpenSW/archive/refs/heads/main.zip'
    try {
        $script:DownloadJob = Start-Job -ArgumentList $url, $script:DownloadZip, $script:DownloadStage -ScriptBlock {
            param($Url, $ZipFile, $StageRoot)
            $ErrorActionPreference = 'Stop'
            $ProgressPreference = 'SilentlyContinue'
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri $Url -OutFile $ZipFile -UseBasicParsing -TimeoutSec 180 `
                -Headers @{'User-Agent' = 'OpenSW-GUI'}
            Expand-Archive -LiteralPath $ZipFile -DestinationPath $StageRoot -Force
            $extracted = Join-Path $StageRoot 'OpenSW-main'
            foreach ($req in @('src\sldprt', 'tools', 'pyproject.toml')) {
                if (-not (Test-Path (Join-Path $extracted $req))) {
                    throw "Downloaded archive is missing: $req"
                }
            }
            $keep = @('src', 'tools', 'pyproject.toml', 'LICENSE', 'NOTICE')
            Get-ChildItem -LiteralPath $extracted -Force |
                Where-Object { $keep -notcontains $_.Name } |
                Remove-Item -Recurse -Force
            foreach ($req in @('src\sldprt', 'tools', 'pyproject.toml')) {
                if (-not (Test-Path (Join-Path $extracted $req))) {
                    throw "Pruned project is missing: $req"
                }
            }
            'OK'
        }
    } catch {
        Write-Log "無法啟動下載工作: $($_.Exception.Message)"
        Set-Status '下載 OpenSW 專案啟動失敗，詳見紀錄'
        Clear-DownloadTemp
        return
    }
    Set-Busy $true '下載 OpenSW 專案中...'
    Write-Log "下載 OpenSW 專案: $url"
    $script:DownloadTimer.Start()
}
$MenuDownloadOpenSw.Add_Click({ Invoke-DownloadOpenSw })

$BtnInstallPython.Add_Click({ Install-Python })
$MenuInstallPython.Add_Click({ Install-Python })
$BtnInstallOcc.Add_Click({ Install-Occ })
$MenuInstallOcc.Add_Click({ Install-Occ })

function Invoke-EnvCheck {
    Start-Bridge @('check', '--opensw', $script:OpenSwFolder) {
        param($result)
        $script:PythonVersion = $result.python
        $script:OcpInstalled = [bool]$result.ocp
        $script:EnvChecked = $true
        Write-Log ("Python {0} / OpenSW: {1}" -f $result.python, $result.opensw)
        if (-not $result.opensw_ok) {
            Write-Log "OpenSW 資料夾不正確 (找不到 src\sldprt): $script:OpenSwFolder。請由「設定」選單指定專案資料夾，或用「下載/更新 OpenSW 專案」下載到腳本目錄 OpenSW-main"
        }
        Write-Log ("olefile: {0}" -f $(if ($result.olefile) { '已安裝' } else { '未安裝 -> pip install olefile (安裝 OCC 時也會一併安裝)' }))
        if ($result.ocp) {
            Write-Log 'OpenCASCADE: 已安裝，零件可 3D 預覽'
        } else {
            Write-Log 'OpenCASCADE: 未安裝 -> 零件只能顯示 2D 預覽圖 (不能轉動)。安裝: 按左下角「安裝 OCC」(在 OpenSW 資料夾執行 pip install -e ".[occ]")'
        }
        if (-not (Test-PythonAtLeast310 $result.python)) {
            Write-Log 'Python 低於 3.10: 左下角/「設定」選單「安裝 Python」可用 (winget install --id Python.Python.3.14 --source winget)'
        }
        if ($result.python -match '^(\d+)\.(\d+)' -and
            ([int]$Matches[1] -gt 3 -or ([int]$Matches[1] -eq 3 -and [int]$Matches[2] -ge 15))) {
            Write-Log '注意: 目前 Python 版本較新，OCC 若無此版本 wheel，零件 3D 預覽需改用 3.14 執行 GUI'
        }
        Update-InstallButtons
        Set-Status '環境檢查完成'
    } '檢查環境' {
        param($msg)
        $script:PythonVersion = $null
        $script:OcpInstalled = $false
        $script:EnvChecked = $true
        Write-Log '未偵測到可用的 Python (py -3): 左下角/「設定」選單「安裝 Python」可用，安裝 3.14 後會自動重新檢查'
        Update-InstallButtons
        Set-Status '未偵測到 Python，可安裝 Python 3.14'
    }
}
(Get-Ctrl 'MenuCheck').Add_Click({ Invoke-EnvCheck })
$window.Add_Loaded({ Invoke-EnvCheck })

(Get-Ctrl 'MenuSetOpenSw').Add_Click({
    $dlg = [System.Windows.Forms.FolderBrowserDialog]::new()
    $dlg.Description = '選擇 OpenSW 專案資料夾 (含 src / tools)'
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $script:OpenSwFolder = $dlg.SelectedPath
        Write-Log "OpenSW 專案資料夾: $script:OpenSwFolder"
        Invoke-EnvCheck
    }
})

$MenuProjOrtho.Add_Click({
    $MenuProjOrtho.IsChecked = $true; $MenuProjPersp.IsChecked = $false
    Set-Projection 'ortho'
})
$MenuProjPersp.Add_Click({
    $MenuProjPersp.IsChecked = $true; $MenuProjOrtho.IsChecked = $false
    Set-Projection 'persp'
})
function Sync-ModeMenu {
    $MenuModeShaded.IsChecked = $script:DisplayMode -eq 'shaded'
    $MenuModeShadedEdges.IsChecked = $script:DisplayMode -eq 'shaded-edges'
    $MenuModeWireframe.IsChecked = $script:DisplayMode -eq 'wireframe'
}
(Get-Ctrl 'ModeShaded').Add_Checked({ $script:DisplayMode = 'shaded'; Sync-ModeMenu; Apply-DisplayMode })
(Get-Ctrl 'ModeShadedEdges').Add_Checked({ $script:DisplayMode = 'shaded-edges'; Sync-ModeMenu; Apply-DisplayMode })
(Get-Ctrl 'ModeWireframe').Add_Checked({ $script:DisplayMode = 'wireframe'; Sync-ModeMenu; Apply-DisplayMode })
$MenuModeShaded.Add_Click({ (Get-Ctrl 'ModeShaded').IsChecked = $true })
$MenuModeShadedEdges.Add_Click({ (Get-Ctrl 'ModeShadedEdges').IsChecked = $true })
$MenuModeWireframe.Add_Click({ (Get-Ctrl 'ModeWireframe').IsChecked = $true })
(Get-Ctrl 'BtnFit').Add_Click({ Fit-View })
(Get-Ctrl 'BtnIso').Add_Click({ Set-View 35 25 })
(Get-Ctrl 'BtnFront').Add_Click({ Set-View 0 0 })
(Get-Ctrl 'BtnTop').Add_Click({ Set-View 0 90 })
(Get-Ctrl 'BtnRight').Add_Click({ Set-View 90 0 })
(Get-Ctrl 'MenuZoomIn').Add_Click({ Zoom-Step 1.25 })
(Get-Ctrl 'MenuZoomOut').Add_Click({ Zoom-Step 0.8 })
(Get-Ctrl 'MenuFit').Add_Click({ Fit-View })
(Get-Ctrl 'MenuViewIso').Add_Click({ Set-View 35 25 })
(Get-Ctrl 'MenuViewFront').Add_Click({ Set-View 0 0 })
(Get-Ctrl 'MenuViewBack').Add_Click({ Set-View 180 0 })
(Get-Ctrl 'MenuViewTop').Add_Click({ Set-View 0 90 })
(Get-Ctrl 'MenuViewBottom').Add_Click({ Set-View 0 -90 })
(Get-Ctrl 'MenuViewRight').Add_Click({ Set-View 90 0 })
(Get-Ctrl 'MenuViewLeft').Add_Click({ Set-View -90 0 })

$script:PanelVisible = $true
function Set-Panel([bool]$Visible) {
    $script:PanelVisible = $Visible
    $LeftCol.Width = if ($Visible) { [System.Windows.GridLength]::new(290) } else { [System.Windows.GridLength]::new(0) }
    $SplitCol.Width = if ($Visible) { [System.Windows.GridLength]::new(5) } else { [System.Windows.GridLength]::new(0) }
    $SidePanel.Visibility = if ($Visible) { 'Visible' } else { 'Collapsed' }
    $Splitter.Visibility = if ($Visible) { 'Visible' } else { 'Collapsed' }
    $MenuTogglePanel.IsChecked = $Visible
}
$MenuTogglePanel.Add_Click({ Set-Panel $MenuTogglePanel.IsChecked })

$script:LogVisible = $true
function Set-LogVisible([bool]$Visible) {
    $script:LogVisible = $Visible
    $LogRow.Height = if ($Visible) { [System.Windows.GridLength]::new(120) } else { [System.Windows.GridLength]::new(0) }
    $TxtLog.Visibility = if ($Visible) { 'Visible' } else { 'Collapsed' }
    $MenuToggleLog.IsChecked = $Visible
}
$MenuToggleLog.Add_Click({ Set-LogVisible $MenuToggleLog.IsChecked })

# 自適應: 視窗 DIP 寬度跨越門檻時自動收合/展開側欄與提示。
# (720P@250% 約 512 DIP 寬、4K@100% 為 3840 DIP，兩端都涵蓋)
$script:WidthMode = ''
$window.Add_SizeChanged({
    $w = $window.ActualWidth
    $mode = if ($w -lt 760) { 'small' } elseif ($w -lt 1100) { 'medium' } else { 'large' }
    if ($mode -eq $script:WidthMode) { return }
    $script:WidthMode = $mode
    switch ($mode) {
        'small'  { Set-Panel $false; $TxtHint.Visibility = 'Collapsed' }
        'medium' { Set-Panel $true; $LeftCol.Width = [System.Windows.GridLength]::new(240); $TxtHint.Visibility = 'Visible' }
        'large'  { Set-Panel $true; $LeftCol.Width = [System.Windows.GridLength]::new(290); $TxtHint.Visibility = 'Visible' }
    }
})

# --- 3D 操作: 轉動 / 縮放 / 平移 ---
$script:DragMode = $null
$script:LastPos = $null
$PreviewGrid.Add_MouseLeftButtonDown({
    param($sender, $e)
    if ($e.ClickCount -eq 2) { Fit-View; return }
    $script:DragMode = 'rotate'
    $script:LastPos = $e.GetPosition($PreviewGrid)
    [void]$PreviewGrid.CaptureMouse()
})
$PreviewGrid.Add_MouseRightButtonDown({
    param($sender, $e)
    $script:DragMode = 'pan'
    $script:LastPos = $e.GetPosition($PreviewGrid)
    [void]$PreviewGrid.CaptureMouse()
})
$PreviewGrid.Add_MouseUp({
    $script:DragMode = $null
    $PreviewGrid.ReleaseMouseCapture()
})
$PreviewGrid.Add_MouseMove({
    param($sender, $e)
    if (-not $script:DragMode -or $null -eq $script:LastPos) { return }
    $pos = $e.GetPosition($PreviewGrid)
    $dx = $pos.X - $script:LastPos.X
    $dy = $pos.Y - $script:LastPos.Y
    $script:LastPos = $pos
    if ($script:PreviewKind -eq 'image') {
        $script:ImgTranslate.X += $dx
        $script:ImgTranslate.Y += $dy
    } elseif ($script:DragMode -eq 'rotate') {
        $script:Yaw -= $dx * 0.5
        $script:Pitch = [Math]::Max(-90, [Math]::Min(90, $script:Pitch + $dy * 0.5))
        Update-Camera
    } else {
        $look = $Cam.LookDirection; $look.Normalize()
        $right = [System.Windows.Media.Media3D.Vector3D]::CrossProduct($look, $Cam.UpDirection)
        $right.Normalize()
        $up = [System.Windows.Media.Media3D.Vector3D]::CrossProduct($right, $look)
        $h = [Math]::Max(1, $PreviewGrid.ActualHeight)
        $worldPerPixel = if ($script:Projection -eq 'ortho') {
            $script:OrthoWidth / [Math]::Max(1, $PreviewGrid.ActualWidth)
        } else {
            2 * $script:Distance * [Math]::Tan(22.5 * [Math]::PI / 180) / $h
        }
        $script:Target = $script:Target - $right * ($dx * $worldPerPixel) + $up * ($dy * $worldPerPixel)
        Update-Camera
    }
})
function Invoke-WheelZoom($e) {
    if ($e.Handled) { return }
    $pos = $e.GetPosition($PreviewGrid)
    if ($pos.X -lt 0 -or $pos.Y -lt 0 -or
        $pos.X -gt $PreviewGrid.ActualWidth -or $pos.Y -gt $PreviewGrid.ActualHeight) { return }
    Zoom-Step ([Math]::Exp($e.Delta / 600.0))
    $e.Handled = $true
}
# 三層掛載: 任一層收到即處理並標記 Handled, 避免子控件攔截或路由遺漏
$window.Add_PreviewMouseWheel({ param($sender, $e) Invoke-WheelZoom $e })
$PreviewGrid.Add_PreviewMouseWheel({ param($sender, $e) Invoke-WheelZoom $e })
$ImgPreview.Add_PreviewMouseWheel({ param($sender, $e) Invoke-WheelZoom $e })
$ImgPreview.Add_MouseWheel({ param($sender, $e) Invoke-WheelZoom $e })
$PreviewGrid.Add_MouseWheel({ param($sender, $e) Invoke-WheelZoom $e })
(Get-Ctrl 'BtnZoomIn').Add_Click({ Zoom-Step 1.25 })
(Get-Ctrl 'BtnZoomOut').Add_Click({ Zoom-Step 0.8 })
$window.Add_KeyDown({
    param($sender, $e)
    if ($e.OriginalSource -is [System.Windows.Controls.TextBox]) { return }
    if ($e.Key -eq 'F') { Fit-View }
    elseif ($e.Key -eq 'OemPlus' -or $e.Key -eq 'Add') { Zoom-Step 1.25 }
    elseif ($e.Key -eq 'OemMinus' -or $e.Key -eq 'Subtract') { Zoom-Step 0.8 }
    elseif ($e.Key -eq 'R') { Set-View 35 25; Fit-View }
})

Update-Camera
Write-Log "OpenSW GUI 就緒。專案資料夾: $script:OpenSwFolder"
Write-Log '先按「檢查環境」確認 Python / olefile / OpenCASCADE，再載入檔案。'
[void]$window.ShowDialog()
