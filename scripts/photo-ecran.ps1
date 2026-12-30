# photo-ecran.ps1 <dossier>     attend que la leçon soit à l'écran, puis le photographie
param([string]$dossier)
while (-not (Test-Path "$dossier/ecran-pret")) { Start-Sleep -Milliseconds 500 }
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$ecran = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$image = New-Object System.Drawing.Bitmap $ecran.Width, $ecran.Height
[System.Drawing.Graphics]::FromImage($image).CopyFromScreen($ecran.Location, [System.Drawing.Point]::Empty, $ecran.Size)
$image.Save((Join-Path (Resolve-Path $dossier) 'ecran.png'))
