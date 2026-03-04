class ServerTarget {
    [string]$Name
    [string]$FQDN
    [PSCredential]$Credential
    [string]$CredentialPath
    [string]$CredentialUserName
    [hashtable]$Overrides = @{}
    [bool]$IsOnline = $false

    ServerTarget([string]$name) {
        $this.Name = $name
        $this.FQDN = $name
    }

    ServerTarget([string]$name, [string]$fqdn) {
        $this.Name = $name
        $this.FQDN = $fqdn
    }

    [void] SetCredential([PSCredential]$credential) {
        $this.Credential = $credential
    }

    [string] ToString() {
        $status = if ($this.IsOnline) { 'Online' } else { 'Offline' }
        return "{0} ({1})" -f $this.Name, $status
    }
}
