Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTaskGeneric = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.IsGenericMethod }
$op = [Windows.Devices.Bluetooth.BluetoothAdapter]::GetDefaultAsync()
$adapter = $asTaskGeneric[0].MakeGenericMethod([Windows.Devices.Bluetooth.BluetoothAdapter]).Invoke($null, @($op)).Result
Write-Host "Bluetooth Adapter present: $( $adapter -ne $null )"
if ($adapter) {
    Write-Host "Peripheral Role Supported: $( $adapter.IsPeripheralRoleSupported )"
    Write-Host "Central Role Supported:    $( $adapter.IsCentralRoleSupported )"
}
