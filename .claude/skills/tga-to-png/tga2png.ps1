param([string]$In, [string]$Out, [int]$Size = 0)
# Uncompressed 32-bit TGA (type 2) -> PNG. Honors the top-left origin bit (0x20).
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$b = [IO.File]::ReadAllBytes($In)
if ($b[2] -ne 2 -or $b[16] -ne 32) { throw "unsupported TGA: $In" }
$w = $b[12] + 256 * $b[13]; $h = $b[14] + 256 * $b[15]
$topDown = ($b[17] -band 0x20) -ne 0
$off = 18 + $b[0]
$bmp = New-Object System.Drawing.Bitmap $w, $h, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
$rect = New-Object System.Drawing.Rectangle 0, 0, $w, $h
$data = $bmp.LockBits($rect, 'WriteOnly', $bmp.PixelFormat)
$row = $w * 4
for ($y = 0; $y -lt $h; $y++) {
    $srcY = if ($topDown) { $y } else { $h - 1 - $y }
    [Runtime.InteropServices.Marshal]::Copy($b, $off + $srcY * $row, [IntPtr]($data.Scan0.ToInt64() + $y * $data.Stride), $row)
}
$bmp.UnlockBits($data)
if ($Size -gt 0 -and $Size -ne $w) {
    $s = New-Object System.Drawing.Bitmap $Size, $Size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($s)
    $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.DrawImage($bmp, 0, 0, $Size, $Size); $g.Dispose(); $bmp.Dispose(); $bmp = $s
}
New-Item -ItemType Directory -Force (Split-Path $Out) | Out-Null
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
"$Out ($w x $h -> $($bmp.Width))"
