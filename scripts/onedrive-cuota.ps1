# Cuota de 100 MB y sin compartir para los OneDrive de las cuentas temporales de Office (@edu.laplaceta.org).
# Lo ejecuta una persona con rol de administracion de SharePoint, a mano o como tarea programada diaria
# (el OneDrive se crea al primer acceso del estudiante). No cambia nada fuera de esas cuentas.
# Requisito: modulo Microsoft.Online.SharePoint.PowerShell.
# Uso: ./scripts/onedrive-cuota.ps1 -AdminUrl https://<tenant>-admin.sharepoint.com [-WhatIf]
[CmdletBinding(SupportsShouldProcess)]
param(
  [Parameter(Mandatory)] [string] $AdminUrl,
  [int] $CuotaMB = 100,                     # decidido por el responsable el 2026-12-15
  [string] $Sufijo = '_edu_laplaceta_org'   # edu.laplaceta.org tal como aparece en la URL del OneDrive
)
$ErrorActionPreference = 'Stop'
Connect-SPOService -Url $AdminUrl
$sitios = Get-SPOSite -IncludePersonalSite $true -Limit All -Filter "Url -like '-my.sharepoint.com/personal/'" |
  Where-Object { $_.Url.TrimEnd('/') -like "*$Sufijo" }
foreach ($s in $sitios) {
  if ($s.StorageQuota -eq $CuotaMB -and $s.SharingCapability -eq 'Disabled') { continue }
  if ($PSCmdlet.ShouldProcess($s.Url, "Cuota $CuotaMB MB y sin compartir")) {
    Set-SPOSite -Identity $s.Url -StorageQuota $CuotaMB -StorageQuotaWarningLevel ([int]($CuotaMB * 0.8)) -SharingCapability Disabled
    Write-Output "OK $($s.Url)"
  }
}
Write-Output "Revisados $($sitios.Count) OneDrive de estudiantes."
