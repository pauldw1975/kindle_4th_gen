param([Parameter(Mandatory = $true)][string] $OutputPath)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$form = [System.Windows.Forms.Form]::new()
$form.Text = 'Kindle Wi-Fi test'
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.ClientSize = [System.Drawing.Size]::new(410, 186)
$form.MaximizeBox = $false
$form.MinimizeBox = $false
$form.TopMost = $true

$networkLabel = [System.Windows.Forms.Label]::new()
$networkLabel.Text = '2.4 GHz Wi-Fi network name (SSID)'
$networkLabel.SetBounds(16, 14, 374, 20)
$network = [System.Windows.Forms.TextBox]::new()
$network.SetBounds(16, 39, 378, 25)

$passwordLabel = [System.Windows.Forms.Label]::new()
$passwordLabel.Text = 'Wi-Fi password (WPA2 personal)'
$passwordLabel.SetBounds(16, 74, 374, 20)
$password = [System.Windows.Forms.TextBox]::new()
$password.SetBounds(16, 99, 378, 25)
$password.UseSystemPasswordChar = $true

$save = [System.Windows.Forms.Button]::new()
$save.Text = 'Save for test'
$save.SetBounds(184, 143, 103, 27)
$save.DialogResult = 'OK'
$cancel = [System.Windows.Forms.Button]::new()
$cancel.Text = 'Cancel'
$cancel.SetBounds(299, 143, 95, 27)
$cancel.DialogResult = 'Cancel'
$form.AcceptButton = $save
$form.CancelButton = $cancel
$form.Controls.AddRange(@($networkLabel, $network, $passwordLabel, $password, $save, $cancel))

$utf8 = [System.Text.UTF8Encoding]::new($false)
try {
    while ($form.ShowDialog() -eq 'OK') {
        $ssid = $utf8.GetBytes($network.Text)
        if ($ssid.Length -lt 1 -or $ssid.Length -gt 32 -or
            $password.Text -notmatch '^(?:[ -~]{8,63}|[0-9a-fA-F]{64})$') {
            $null = [System.Windows.Forms.MessageBox]::Show('Enter a valid Wi-Fi network name and password.', 'Kindle Wi-Fi test')
            continue
        }
        if ($password.Text.Length -eq 64) {
            $key = $password.Text.ToLowerInvariant()
        } else {
            $derive = [System.Security.Cryptography.Rfc2898DeriveBytes]::new($password.Text, $ssid, 4096)
            try {
                $key = [BitConverter]::ToString($derive.GetBytes(32)).Replace('-', '').ToLowerInvariant()
            } finally { $derive.Dispose() }
        }
        $ssidHex = [BitConverter]::ToString($ssid).Replace('-', '').ToLowerInvariant()
        $profile = @(
            'ctrl_interface=/probe/wpa_ctrl', 'ap_scan=2', 'network={',
            "    ssid=$ssidHex", "    psk=$key", '    proto=RSN',
            '    key_mgmt=WPA-PSK', '    pairwise=CCMP', '    group=CCMP', '}', ''
        ) -join "`n"
        [System.IO.File]::WriteAllText($OutputPath, $profile, $utf8)
        break
    }
} finally {
    $password.Clear()
    $form.Dispose()
}
