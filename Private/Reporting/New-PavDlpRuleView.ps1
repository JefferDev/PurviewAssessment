# Vista de reglas DLP: traduce las propiedades del cmdlet a lo que la regla
# hace (si se cumple / entonces / avisos / alertas). Lo usan el informe
# individual, el consolidado y el Excel, de modo que los tres dicen lo mismo.

function Format-PavDlpCount {
    # Mincount/Maxcount a texto: '21 a 49', '50 o más'. Maxcount -1 es sin límite.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Position = 0)][object]$Sit)
    $min = 1; $max = -1
    $a = "$(Get-PavProp $Sit 'Mincount' '')"; $b = "$(Get-PavProp $Sit 'Maxcount' '')"
    if ($a) { [void][int]::TryParse($a, [ref]$min) }
    if ($b) { [void][int]::TryParse($b, [ref]$max) }
    if ($max -lt 0) { return "$min o más" }
    if ($min -eq $max) { return "$min" }
    return "$min a $max"
}

function Get-PavDlpGroupItem {
    # Tipos sensibles y etiquetas de un grupo, con sus valores ya legibles
    [CmdletBinding()]
    param([Parameter(Position = 0)][AllowNull()][object]$Group)
    foreach ($s in @(Get-PavGroupSits $Group)) { if ($null -ne $s) { ConvertTo-PavDlpItem $s } }
    foreach ($l in @(Get-PavGroupLabels $Group)) {
        if ($null -eq $l) { continue }
        $n = "$(Get-PavProp $l 'Name' (Get-PavProp $l 'Id' ''))"
        if ($n) { [pscustomobject]@{ Kind = 'Label'; Name = $n; Confidence = ''; Count = '' } }
    }
}

function ConvertTo-PavDlpItem {
    [CmdletBinding()]
    param([Parameter(Position = 0)][object]$Sit)
    $id = "$(Get-PavProp $Sit 'Id' '')"
    $n  = "$(Get-PavProp $Sit 'Name' '')"
    if (-not $n) {
        if (-not $id) { return }
        # El servicio no devuelve el nombre de algunos clasificadores
        $n = if ("$(Get-PavProp $Sit 'Classifiertype' '')" -match 'MLModel|Trainable') { "Clasificador entrenable ($id)" } else { "Sin nombre en la regla ($id)" }
    }
    $c = "$(Get-PavProp $Sit 'Confidencelevel' '')"
    $conf = switch ($c) { 'High' { 'Alta' } 'Medium' { 'Media' } 'Low' { 'Baja' } '' { 'No declarada' } default { $c } }
    [pscustomobject]@{ Kind = 'Sit'; Name = $n; Confidence = $conf; Count = (Format-PavDlpCount $Sit) }
}

function New-PavDlpItemsHtml {
    # Un grupo de tipos sensibles o etiquetas. Si todos comparten confianza e
    # instancias se muestran una sola vez; si no, en tabla.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][object[]]$Item, [Parameter()][string]$Operator = 'Or')

    $n = $Item.Count
    $esLabel = @($Item | Where-Object Kind -eq 'Label').Count -eq $n
    $que = if ($esLabel) { 'etiquetas' } elseif (@($Item | Where-Object Kind -eq 'Label').Count) { 'elementos (tipos de información sensible y etiquetas)' } else { 'tipos de información sensible' }
    $titulo = if ($n -eq 1) { if ($esLabel) { 'Tiene la etiqueta' } else { 'Contiene' } }
              elseif ($Operator -match '^And$') { "Todos estos $n $que" }
              elseif ($Operator -match '^Not$') { "Ninguno de estos $n $que" }
              else { "Cualquiera de estos $n $que" }
    if ($esLabel) { $titulo = $titulo -replace 'estos', 'estas' -replace 'Todos', 'Todas' -replace 'Ninguno', 'Ninguna' }
    $h = "<div class='pav-r-op'>$titulo</div>"
    $chips = { param($l) (@($l | ForEach-Object { "<span class='pav-r-sit$(if ($_.Kind -eq 'Label') { ' lbl' })'>$(ConvertTo-PavHtml $_.Name)</span>" }) -join '') }

    if ($esLabel -or @($Item | ForEach-Object { "$($_.Confidence)|$($_.Count)" } | Select-Object -Unique).Count -eq 1) {
        if (-not $esLabel) { $h += "<div class='pav-r-meta'>Confianza <b>$(ConvertTo-PavHtml $Item[0].Confidence)</b> Instancias <b>$(ConvertTo-PavHtml $Item[0].Count)</b></div>" }
        if ($n -le 12) { return $h + "<div class='pav-r-sits'>$(& $chips $Item)</div>" }
        return $h + "<div class='pav-r-sits'>$(& $chips ($Item | Select-Object -First 6))</div><details class='pav-r-more'><summary>Ver los $($n - 6) restantes</summary><div class='pav-r-sits'>$(& $chips ($Item | Select-Object -Skip 6))</div></details>"
    }
    $filas = @($Item | ForEach-Object { "<tr><td>$(ConvertTo-PavHtml $_.Name)</td><td>$(ConvertTo-PavHtml $_.Confidence)</td><td>$(ConvertTo-PavHtml $_.Count)</td></tr>" }) -join ''
    $tabla = "<table class='pav-r-table'><tr><th>Tipo</th><th>Confianza</th><th>Instancias</th></tr>$filas</table>"
    if ($n -le 12) { return $h + $tabla }
    return $h + "<details class='pav-r-more'><summary>Ver los $n con su confianza e instancias</summary>$tabla</details>"
}

function New-PavDlpSensitiveHtml {
    # Condición de contenido: lista directa, o grupos unidos por un operador
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Position = 0)][AllowNull()][object]$Value)

    $vals = @(ConvertFrom-PavJsonValue $Value | Where-Object { $null -ne $_ -and $_ -isnot [string] })
    $directos = @(foreach ($v in $vals) { if (-not (Get-PavProp $v 'Groups')) { ConvertTo-PavDlpItem $v } })
    $bloques = @()
    if ($directos.Count -gt 0) { $bloques += "<div class='pav-r-grp'>$(New-PavDlpItemsHtml -Item $directos)</div>" }

    foreach ($v in $vals) {
        $grupos = @(foreach ($g in @(Get-PavProp $v 'Groups')) {
            if ($null -eq $g) { continue }
            $it = @(Get-PavDlpGroupItem $g)
            if ($it.Count -gt 0) { [pscustomobject]@{ Name = "$(Get-PavProp $g 'Name' '')"; Op = "$(Get-PavProp $g 'Operator' 'Or')"; Items = $it } }
        })
        if ($grupos.Count -eq 0) { continue }
        $entre = "$(Get-PavProp $v 'Operator' 'And')"

        # Muchos grupos de dos datos son una lista de combinaciones
        if ($grupos.Count -gt 4 -and @($grupos | Where-Object { $_.Items.Count -ne 2 -or $_.Op -notmatch '^And$' }).Count -eq 0) {
            $filas = @($grupos | ForEach-Object {
                $a, $b = $_.Items
                $det = { param($x) if ($x.Kind -eq 'Label') { '' } else { "$($x.Confidence), $($x.Count)" } }
                $da = & $det $a; $db = & $det $b
                $d = if ($da -eq $db) { $da } else { "$da / $db" }
                "<tr><td>$(ConvertTo-PavHtml $a.Name)</td><td class='y'>Y</td><td>$(ConvertTo-PavHtml $b.Name)</td><td>$(ConvertTo-PavHtml $d)</td></tr>"
            })
            $cab = '<tr><th>Dato 1</th><th></th><th>Dato 2</th><th>Confianza, instancias</th></tr>'
            $tit = if ($entre -match '^Or$') { "Cualquiera de estas $($grupos.Count) combinaciones" } else { "Todas estas $($grupos.Count) combinaciones" }
            $bloques += "<div class='pav-r-grp'><div class='pav-r-op'>$tit</div><table class='pav-r-table'>$cab$(($filas | Select-Object -First 3) -join '')</table><details class='pav-r-more'><summary>Ver las $($grupos.Count - 3) restantes</summary><table class='pav-r-table'>$cab$(($filas | Select-Object -Skip 3) -join '')</table></details></div>"
            continue
        }
        $partes = @($grupos | ForEach-Object {
            $nom = if ($grupos.Count -gt 1 -and $_.Name -and $_.Name -ne 'Default') { "<div class='pav-r-gn'>$(ConvertTo-PavHtml $_.Name)</div>" } else { '' }
            "<div class='pav-r-grp'>$nom$(New-PavDlpItemsHtml -Item @($_.Items) -Operator $_.Op)</div>"
        })
        $bloques += $partes -join (New-PavDlpJoinHtml $entre)
    }
    return $bloques -join (New-PavDlpJoinHtml 'Or')
}

function New-PavDlpJoinHtml {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Position = 0)][string]$Operator)
    $t = if ($Operator -match '^Or$') { 'O' } else { 'Y' }
    return "<div class='pav-r-join'><span>$t</span></div>"
}

function Get-PavDlpConditionLabel {
    # Nombre legible de una condición; las no previstas conservan el del cmdlet
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Position = 0)][string]$Name)
    $m = @{
        AccessScope = 'Se comparte con'; FromScope = 'El remitente es'; ContentIsShared = 'El contenido está compartido'
        SenderDomainIs = 'Dominio del remitente'; RecipientDomainIs = 'Dominio del destinatario'
        From = 'Remitente'; FromMemberOf = 'Remitente miembro de'; SentTo = 'Destinatario'; SentToMemberOf = 'Destinatario miembro de'
        SharedWithDomain = 'Se comparte con el dominio'; SenderIPRanges = 'IP del remitente'; SenderType = 'Tipo de remitente'
        SenderAddressLocation = 'Dónde se busca al remitente'
        ContentExtensionMatchesWords = 'Extensión del archivo'; ContentFileTypeMatches = 'Tipo de archivo'
        DocumentNameMatchesWords = 'Nombre del documento contiene'; DocumentNameMatchesPatterns = 'Nombre del documento coincide con'
        DocumentContainsWords = 'El documento contiene'; DocumentMatchesPatterns = 'El documento coincide con'
        SubjectContainsWords = 'El asunto contiene'; SubjectMatchesPatterns = 'El asunto coincide con'
        SubjectOrBodyContainsWords = 'El asunto o el cuerpo contiene'; SubjectOrBodyMatchesPatterns = 'El asunto o el cuerpo coincide con'
        HeaderContainsWords = 'El encabezado contiene'; HeaderMatchesPatterns = 'El encabezado coincide con'
        FromAddressContainsWords = 'La dirección del remitente contiene'; FromAddressMatchesPatterns = 'La dirección del remitente coincide con'
        AnyOfRecipientAddressContainsWords = 'La dirección del destinatario contiene'; AnyOfRecipientAddressMatchesPatterns = 'La dirección del destinatario coincide con'
        ContentPropertyContainsWords = 'Propiedad del documento'; ContentCharacterSetContainsWords = 'Juego de caracteres'
        DocumentIsPasswordProtected = 'El documento tiene contraseña'; DocumentIsUnsupported = 'El archivo no se puede analizar'
        ContentIsNotLabeled = 'El contenido no tiene etiqueta'; AttachmentIsNotLabeled = 'El adjunto no tiene etiqueta'; MessageIsNotLabeled = 'El mensaje no tiene etiqueta'
        HasSenderOverride = 'El remitente omitió la directiva'; ProcessingLimitExceeded = 'El análisis no se completó'
        DocumentCreatedBy = 'Documento creado por'; DocumentCreatedByMemberOf = 'Documento creado por miembro de'
        DocumentSizeOver = 'Documento mayor de'; MessageSizeOver = 'Mensaje mayor de'; AttachmentCountOver = 'Más adjuntos que'
        MessageTypeMatches = 'Tipo de mensaje'; WithImportance = 'Importancia'
    }
    if ($m.ContainsKey($Name)) { return $m[$Name] }
    return $Name
}

function New-PavDlpConditionItemHtml {
    # Una condición simple: nombre legible y sus valores
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Name, [Parameter()][AllowNull()][object]$Value)

    $vals = @(foreach ($v in @($Value)) {
        if ($null -eq $v) { continue }
        if ($v -is [bool]) { if ($v) { 'Sí' } else { 'No' } }
        elseif ($v -is [string] -or $v -is [ValueType]) { "$v" }
        else { ConvertTo-PavReadableValue $v }
    }) | Where-Object { "$_".Trim() }
    $vals = @($vals)
    if ($Name -in 'AccessScope', 'FromScope') {
        $vals = @($vals | ForEach-Object { switch ($_) { 'NotInOrganization' { 'personas externas a la organización' } 'InOrganization' { 'personas de la organización' } default { $_ } } })
    }
    $et = ConvertTo-PavHtml (Get-PavDlpConditionLabel $Name)
    if ($vals.Count -eq 0 -or ($vals.Count -eq 1 -and $vals[0] -in 'Sí', 'True')) { return "<div class='pav-r-grp'><div class='pav-r-op'>$et</div></div>" }
    if ($vals.Count -eq 1) { return "<div class='pav-r-grp'><div class='pav-r-op'>${et}: <span class='pav-r-val'>$(ConvertTo-PavHtml $vals[0])</span></div></div>" }
    $chips = { param($l) (@($l | ForEach-Object { "<span class='pav-r-sit'>$(ConvertTo-PavHtml $_)</span>" }) -join '') }
    $h = "<div class='pav-r-op'>$et</div><div class='pav-r-sits'>$(& $chips ($vals | Select-Object -First 12))</div>"
    if ($vals.Count -gt 12) { $h += "<details class='pav-r-more'><summary>Ver los $($vals.Count - 12) restantes</summary><div class='pav-r-sits'>$(& $chips ($vals | Select-Object -Skip 12))</div></details>" }
    return "<div class='pav-r-grp'>$h</div>"
}

function New-PavDlpNodeHtml {
    # Nodo del árbol de AdvancedRule (recursivo)
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Position = 0)][AllowNull()][object]$Node)
    if ($null -eq $Node) { return '' }
    $nombre = "$(Get-PavProp $Node 'ConditionName' '')"
    if ($nombre) {
        $valor = Get-PavProp $Node 'Value'
        if ($nombre -eq 'ContentContainsSensitiveInformation') { return (New-PavDlpSensitiveHtml $valor) }
        return (New-PavDlpConditionItemHtml -Name $nombre -Value $valor)
    }
    $op   = "$(Get-PavProp $Node 'Operator' 'And')"
    $hijos = @(foreach ($s in @(Get-PavProp $Node 'SubConditions')) { New-PavDlpNodeHtml $s }) | Where-Object { $_ }
    $hijos = @($hijos)
    if ($hijos.Count -eq 0) { return '' }
    if ($op -match '^Not$') { return "<div class='pav-r-exc'><div class='pav-r-gn'>Excepto si</div>$($hijos -join (New-PavDlpJoinHtml 'Or'))</div>" }
    $j = $hijos -join (New-PavDlpJoinHtml $op)
    # Un subgrupo OR dentro de un AND necesita delimitarse para no confundirse
    if ($hijos.Count -gt 1 -and $op -match '^Or$') { return "<div class='pav-r-sub'>$j</div>" }
    return $j
}

function New-PavDlpConditionsHtml {
<#
.SYNOPSIS
    Bloque 'Si se cumple' de una regla DLP, desde AdvancedRule o desde las
    propiedades sueltas de una regla clásica.
#>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][object]$Rule)

    $json = "$(Get-PavProp $Rule 'AdvancedRuleRaw' '')"
    if ($json) {
        try {
            $h = New-PavDlpNodeHtml (Get-PavProp ($json | ConvertFrom-Json -ErrorAction Stop) 'Condition')
            if ($h) { return $h }
        }
        catch { Write-Verbose "AdvancedRule no interpretable: $($_.Exception.Message)" }
        $tree = "$(Get-PavProp $Rule 'ConditionsTree' '')"
        if ($tree) { return "<pre class='pav-r-pre'>$(ConvertTo-PavHtml $tree)</pre>" }
    }

    # Regla clásica: las condiciones se exigen todas a la vez
    $sit = {
        param($txt)
        $it = @(foreach ($l in ("$txt" -split "`n" | Where-Object { $_.Trim() })) {
            $p = $l -split '\s*\|\s*'
            $o = [ordered]@{ Name = $p[0] }
            foreach ($x in ($p | Select-Object -Skip 1)) { $k, $v = $x -split ':', 2; if ($k -and $null -ne $v) { $o[$k] = $v } }
            ConvertTo-PavDlpItem ([pscustomobject]$o)
        })
        if ($it.Count) { "<div class='pav-r-grp'>$(New-PavDlpItemsHtml -Item $it)</div>" }
    }
    $lbl = {
        param($txt)
        $it = @("$txt" -split "`n" | Where-Object { $_.Trim() } | ForEach-Object { [pscustomobject]@{ Kind = 'Label'; Name = ($_ -replace '\s*\[ID: [^\]]*\]', ''); Confidence = ''; Count = '' } })
        if ($it.Count) { "<div class='pav-r-grp'>$(New-PavDlpItemsHtml -Item $it)</div>" }
    }
    $noCond = 'BlockAccess', 'BlockAccessScope'
    $si = @(); $exc = @()
    $si  += & $sit (Get-PavProp $Rule 'SensitiveInfoTypes' '')
    $si  += & $lbl (Get-PavProp $Rule 'SensitivityLabels' '')
    $exc += & $sit (Get-PavProp $Rule 'ExceptIfSensitiveInfoTypes' '')
    foreach ($p in $Rule.PSObject.Properties) {
        $base = $p.Name -replace '^ExceptIf', ''
        if ($base -in $noCond -or (Get-PavDlpConditionLabel $base) -eq $base) { continue }
        if ("$($p.Value)" -in '', 'No', 'False') { continue }
        $h = New-PavDlpConditionItemHtml -Name $base -Value ("$($p.Value)" -split ';\s*')
        if ($p.Name -like 'ExceptIf*') { $exc += $h } else { $si += $h }
    }
    $si = @($si | Where-Object { $_ }); $exc = @($exc | Where-Object { $_ })
    $h = if ($si.Count) { $si -join (New-PavDlpJoinHtml 'And') } else { "<p class='pav-r-none'>No se recolectaron condiciones para esta regla.</p>" }
    if ($exc.Count) { $h += "<div class='pav-r-exc'><div class='pav-r-gn'>Excepto si</div>$($exc -join (New-PavDlpJoinHtml 'Or'))</div>" }
    return $h
}

function Get-PavDlpRuleSummary {
<#
.SYNOPSIS
    Resume qué hace una regla DLP: efecto, acciones, avisos y alertas.
.DESCRIPTION
    El efecto se expresa en una sola frase ('Detecta y avisa', 'Bloquea, avisa
    y alerta'). Si la directiva está en simulación, lo que todavía no ocurre
    va en condicional: una regla en simulación no bloquea, bloquearía.
.PARAMETER Rule
    Regla de Get-PurviewDlpData.
.PARAMETER Mode
    Modo de la directiva a la que pertenece.
#>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][object]$Rule,
        [Parameter()][AllowEmptyString()][string]$Mode = ''
    )
    $g   = { param($n) "$(Get-PavProp $Rule $n '')".Trim() }
    $si  = { param($n) (& $g $n) -in 'Sí', 'True' }
    # Los textos de fábrica llegan entre comillas simples de PowerShell
    $lim = { param($s) $s = "$s".Trim(); if ($s.Length -gt 1 -and $s.StartsWith("'") -and $s.EndsWith("'")) { $s = $s.Substring(1, $s.Length - 2) }; $s -replace "''", "'" }

    $sim     = $Mode -match 'Test|Audit' -or $Mode -eq 'Disable'
    $simMuda = $Mode -eq 'TestWithoutNotifications' -or $Mode -eq 'Disable'

    # ── Acciones ──
    $nombres = @{
        CloudEgress = 'Subir a la nube'; CopyPaste = 'Copiar al portapapeles'; RemovableMedia = 'Copiar a USB'
        NetworkShare = 'Copiar a recurso de red'; Print = 'Imprimir'; PasteToBrowser = 'Pegar en el navegador'
        UnallowedApps = 'Abrir con aplicaciones restringidas'; UnallowedBluetoothTransferApps = 'Enviar por Bluetooth'
        UnallowedFtpTransferApps = 'Transferir por FTP'; RemoteDesktopServices = 'Copiar por escritorio remoto'
        AccessByAnyAppDefault = 'Abrir con cualquier otra aplicación'; ScreenCapture = 'Capturar la pantalla'
        UploadText = 'Procesar peticiones en Copilot'; ExcludeContentProcessing = 'Procesar archivos y correos en Copilot'
    }
    $por = [ordered]@{ Block = @(); Warn = @(); Audit = @(); Otro = @() }
    foreach ($campo in 'EndpointRestrictions', 'AppRestrictions', 'BrowserRestrictions') {
        foreach ($par in ((& $g $campo) -split ';\s*' | Where-Object { $_ -match ':' })) {
            $k, $v = $par -split ':\s*', 2
            $t = if ($nombres.ContainsKey($k)) { $nombres[$k] } else { $k }
            $c = switch -Regex ($v) { '^(Block|Deny)' { 'Block' } '^Warn' { 'Warn' } '^Audit' { 'Audit' } default { 'Otro' } }
            if ($c -eq 'Otro') { $t = "$t ($v)" }
            if ($por[$c] -notcontains $t) { $por[$c] += $t }
        }
    }
    if (& $si 'BlockAccess') {
        $por.Block += switch (& $g 'BlockAccessScope') {
            'PerUser'          { 'Acceso de personas externas' }
            'PerAnonymousUser' { 'Acceso con enlaces públicos' }
            'All'              { 'Acceso de todos, salvo el propietario y quien lo modificó' }
            default            { 'Acceso al contenido' }
        }
    }
    if (& $si 'RestrictBrowserAccess') { $por.Block += 'Acceso desde el navegador' }
    $otras = @()
    if (& $si 'Quarantine')          { $otras += 'Envía a cuarentena' }
    if (& $g 'EncryptRMSTemplate')   { $otras += "Cifra con la plantilla '$(& $g 'EncryptRMSTemplate')'" }
    if (& $g 'ApplyRightsProtectionTemplate') { $otras += "Aplica la protección '$(& $g 'ApplyRightsProtectionTemplate')'" }
    if (& $si 'RemoveRMSTemplate')   { $otras += 'Quita el cifrado' }
    if (& $g 'RedirectMessageTo')    { $otras += "Redirige el mensaje a $(& $g 'RedirectMessageTo')" }
    if (& $g 'AddRecipients')        { $otras += "Añade destinatarios: $(& $g 'AddRecipients')" }
    if (& $g 'Moderate')             { $otras += "Exige aprobación: $(& $g 'Moderate')" }
    if (& $g 'PrependSubject')       { $otras += "Antepone al asunto: $(& $g 'PrependSubject')" }
    if (& $g 'ApplyHtmlDisclaimer')  { $otras += 'Añade un aviso legal al mensaje' }
    if (& $g 'ApplyBrandingTemplate') { $otras += "Aplica la plantilla de marca '$(& $g 'ApplyBrandingTemplate')'" }
    if (& $g 'SetHeader')            { $otras += "Modifica el encabezado: $(& $g 'SetHeader')" }
    if (& $g 'RemoveHeader')         { $otras += "Quita el encabezado: $(& $g 'RemoveHeader')" }
    if (& $g 'TriggerPowerAutomateFlow') { $otras += 'Inicia un flujo de Power Automate' }
    if (& $si 'StopPolicyProcessing') { $otras += 'Detiene las demás reglas' }
    $otras += $por.Otro
    if ((& $g 'EndpointDlpRestrictions') -match '(cloudEgressGroup|pasteSensitiveDomainsGroup)=\S') {
        $otras += 'Tiene un trato distinto para algunos grupos de dominios (ver detalle técnico)'
    }

    $acciones = @()
    foreach ($e in @(
        @{ K = 'Block'; T = 'Bloquea';  C = 'Bloquearía'; B = 'Err' }
        @{ K = 'Warn';  T = 'Advierte'; C = 'Advertiría'; B = 'Warn' }
        @{ K = 'Audit'; T = 'Audita';   C = 'Auditaría';  B = 'Info' })) {
        if ($por[$e.K].Count) { $acciones += [pscustomobject]@{ Text = $(if ($sim -and $e.K -ne 'Audit') { $e.C } else { $e.T }); Type = $e.B; Detail = ($por[$e.K] -join ', ') } }
    }

    # ── Avisos al usuario ──
    $quien = @{ Owner = 'propietario'; LastModifier = 'quien lo modificó'; SiteAdmin = 'administrador del sitio' }
    $gente = { param($t) (@("$t" -split '[;,]\s*' | Where-Object { $_ } | ForEach-Object { if ($quien.ContainsKey($_)) { $quien[$_] } else { $_ } }) -join ', ') }
    $avisos = [ordered]@{}
    if (& $g 'NotifyUser') { $avisos['Avisa a'] = & $gente (& $g 'NotifyUser') }
    if (& $g 'NotifyPolicyTipCustomText') { $avisos['Sugerencia en pantalla'] = & $lim (& $g 'NotifyPolicyTipCustomText') }
    if (& $g 'NotifyEmailCustomSubject')  { $avisos['Asunto del correo'] = & $lim (& $g 'NotifyEmailCustomSubject') }
    if (& $g 'NotifyEmailCustomText')     { $avisos['Correo'] = & $lim (& $g 'NotifyEmailCustomText') }
    $ep = & $g 'NotifyEndpointUser'
    if ($ep) {
        $tit = if ($ep -match 'NotificationTitle=default:(.*?)(;\s*\w+=|$)')   { $Matches[1].Trim() } else { '' }
        $con = if ($ep -match 'NotificationContent=default:(.*?)(;\s*\w+=|$)') { $Matches[1].Trim() } else { '' }
        $txt = (@($tit, $con) | Where-Object { $_ }) -join ' — '
        $avisos['Aviso en el equipo'] = if ($txt) { $txt } else { $ep }
    }
    $ov = & $g 'NotifyAllowOverride'
    if ($ov -and $ov -ne 'No') {
        $avisos['Permite omitir la regla'] = (@($ov -split '[;,]\s*' | ForEach-Object { switch ($_) {
            'WithJustification' { 'con justificación' } 'WithoutJustification' { 'sin justificación' }
            'FalsePositive' { 'declarando un falso positivo' } 'WithAcknowledgement' { 'confirmando que conoce la política' } default { $_ } } }) -join ', ')
    }
    $avisa = [bool]((& $g 'NotifyUser') -or $ep)

    # ── Alertas a administradores ──
    $al = & $g 'GenerateAlert'; if ($al -in 'No', 'False') { $al = '' }
    $inc = & $g 'GenerateIncidentReport'; if ($inc -in 'No', 'False') { $inc = '' }
    $sev = switch (& $g 'ReportSeverityLevel') { 'High' { 'Alta' } 'Medium' { 'Media' } 'Low' { 'Baja' } '' { '' } default { $_ } }
    $alertas = [ordered]@{
        'Severidad'            = $(if ($sev) { $sev } else { 'sin definir' })
        'Alerta'               = $(if (-not $al) { 'no se genera' } elseif ($al -in 'true', 'Sí') { 'sí' } else { "sí, a $(& $gente $al)" })
        'Informe de incidente' = $(if ($inc) { "a $(& $gente $inc)" } else { 'no se envía' })
    }
    $alerta = [bool]($al -or $inc)

    # ── Efecto en una frase ──
    $bloquea = $por.Block.Count -gt 0 -or "$(Get-PavProp $Rule 'HasBlockingAction' '')" -eq 'Sí'
    $verbo = if ($bloquea) { if ($sim) { 'Bloquearía' } else { 'Bloquea' } }
             elseif ($por.Warn.Count) { if ($sim) { 'Advertiría' } else { 'Advierte' } }
             else { 'Detecta' }
    $resto = @()
    if ($avisa)  { $resto += $(if ($simMuda) { 'avisaría' } else { 'avisa' }) }
    if ($alerta) { $resto += $(if ($sim) { 'alertaría' } else { 'alerta' }) }
    $texto = switch ($resto.Count) {
        0 { if ($verbo -eq 'Detecta') { 'Solo detecta' } else { $verbo } }
        1 { "$verbo y $($resto[0])" }
        2 { "$verbo, $($resto[0]) y $($resto[1])" }
    }
    [pscustomobject]@{
        Effect = $texto
        Type   = $(if ($bloquea) { 'Err' } elseif ($verbo -match '^Adv') { 'Warn' } elseif ($resto.Count) { 'Info' } else { 'Neutral' })
        Blocks = $bloquea; Notifies = $avisa; Alerts = $alerta
        Simulated = $sim; Silent = $simMuda
        Actions = $acciones; Other = $otras; Notices = $avisos; Alerting = $alertas; Severity = $sev
        ActionText = ((@($acciones | ForEach-Object { "$($_.Text): $($_.Detail)" }) + $otras) -join "`n")
        NoticeText = ((@($avisos.Keys | ForEach-Object { "${_}: $($avisos[$_])" })) -join "`n")
        AlertText  = ((@($alertas.Keys | Where-Object { $_ -ne 'Severidad' } | ForEach-Object { "${_}: $($alertas[$_])" })) -join "`n")
    }
}

function Get-PavDlpDetectText {
    # Qué detecta una regla, en una línea: 'Credit Card Number, 1 a 9 instancias'
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][object]$Rule)
    $sits = @("$(Get-PavProp $Rule 'SensitiveInfoTypes' '')" -split "`n" | Where-Object { $_.Trim() })
    $lbls = @("$(Get-PavProp $Rule 'SensitivityLabels' '')" -split "`n" | Where-Object { $_.Trim() } | Select-Object -Unique)
    $t = @()
    if ($sits.Count) {
        $nom = @($sits | ForEach-Object { ($_ -split '\s*\|')[0].Trim() } | Select-Object -Unique)
        $ins = @($sits | ForEach-Object {
            Format-PavDlpCount ([pscustomobject]@{ Mincount = $(if ($_ -match 'Mincount:(\d+)') { $Matches[1] } else { '' }); Maxcount = $(if ($_ -match 'Maxcount:(-?\d+)') { $Matches[1] } else { '' }) })
        } | Select-Object -Unique)
        $x = if ($nom.Count -eq 1) { $nom[0] } else { "$($nom.Count) tipos de información sensible" }
        if ($ins.Count -eq 1) { $x += ", $($ins[0]) $(if ($ins[0] -eq '1') { 'instancia' } else { 'instancias' })" }
        $t += $x
    }
    if ($lbls.Count) { $t += $(if ($lbls.Count -eq 1) { "etiqueta $($lbls[0] -replace '\s*\[ID: [^\]]*\]', '' -replace '\s*\(Sensitivity\)', '')" } else { "$($lbls.Count) etiquetas" }) }
    if ($t.Count) { return ($t -join '; ') }
    return 'Otras condiciones'
}

function Get-PavDlpRuleDifference {
<#
.SYNOPSIS
    Indica en qué se diferencian las reglas de una directiva: qué detectan y
    con qué severidad. Vacío si no se aprecian diferencias.
.DESCRIPTION
    Compara por separado los tipos, las instancias, la confianza, las
    etiquetas y el resto de condiciones, para no afirmar que 'solo cambia la
    severidad' cuando también cambia el rango de instancias.
.PARAMETER Rule
    Reglas de Get-PurviewDlpData que pertenecen a la misma directiva.
#>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][object[]]$Rule)

    $lineas = { param($r, $n) @("$(Get-PavProp $r $n '')" -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $nombre = { param($l) ($l -split '\s*\|')[0].Trim() }
    $campo  = { param($l, $k) if ($l -match "$k\s*:\s*([^|\s]+)") { $Matches[1] } else { '' } }
    $varia  = { param($valores) @($valores | Select-Object -Unique).Count -gt 1 }

    # Un valor por regla en cada aspecto; el orden de los elementos no cuenta
    $sits = { param($r, $extrae) (@(foreach ($c in 'SensitiveInfoTypes', 'ExceptIfSensitiveInfoTypes') { foreach ($l in (& $lineas $r $c)) { "$c>$(& $nombre $l)>$(& $extrae $l)" } }) | Sort-Object) -join "`n" }
    $tipos = @($Rule | ForEach-Object { & $sits $_ { '' } })
    $inst  = @($Rule | ForEach-Object { & $sits $_ { param($l)
        $max = & $campo $l 'Maxcount'
        "$(& $campo $l 'Mincount')-$(if ($max -ne '-1') { $max })" } })
    $conf  = @($Rule | ForEach-Object { & $sits $_ { param($l) (& $campo $l 'Confidencelevel'), (& $campo $l 'Minconfidence'), (& $campo $l 'Maxconfidence') -join '-' } })
    $etiq  = @($Rule | ForEach-Object { (& $lineas $_ 'SensitivityLabels' | Sort-Object) -join "`n" })

    $mismosTipos = -not (& $varia $tipos)
    $mismasEtiq  = -not (& $varia $etiq)
    # Resto de condiciones, sin lo ya comparado ni el nombre que el
    # administrador da a cada grupo
    $resto = @($Rule | ForEach-Object {
        $r = $_
        if ("$(Get-PavProp $r 'AdvancedRuleRaw' '')") {
            (@(foreach ($l in (& $lineas $r 'ConditionsTree')) {
                if ($l -match '^\[[^\]]*\]\s*(.+)$') { if ($mismosTipos -and $mismasEtiq) { & $nombre $Matches[1] } }
                else { $l -replace "^Grupo '.*' \(", 'Grupo (' }
            }) | Sort-Object) -join "`n"
        }
        else {
            (@(foreach ($p in $r.PSObject.Properties) {
                $base = $p.Name -replace '^ExceptIf', ''
                if ($base -in 'BlockAccess', 'BlockAccessScope' -or (Get-PavDlpConditionLabel $base) -eq $base) { continue }
                if ("$($p.Value)" -notin '', 'No', 'False') { "$($p.Name)=$($p.Value)" }
            }) | Sort-Object) -join "`n"
        }
    })

    $d = @()
    if (-not $mismosTipos) { $d += 'los tipos de información sensible' }
    # Con tipos distintos, instancias y confianza no son comparables uno a uno:
    # se comparan los valores que usa cada regla
    if (-not $mismosTipos) {
        $soloValor = { param($x) @($x | ForEach-Object { (@($_ -split "`n" | Where-Object { $_ } | ForEach-Object { ($_ -split '>')[-1] } | Select-Object -Unique) | Sort-Object) -join ',' }) }
        $inst = & $soloValor $inst; $conf = & $soloValor $conf
    }
    if (& $varia $inst)  { $d += 'la cantidad de instancias' }
    if (& $varia $conf)  { $d += 'el nivel de confianza' }
    if (-not $mismasEtiq) { $d += 'las etiquetas' }
    if (& $varia $resto) { $d += 'otras condiciones' }
    if (& $varia @($Rule | ForEach-Object { "$(Get-PavProp $_ 'ReportSeverityLevel' '')" })) { $d += 'la severidad' }
    return $d
}

function Get-PavDlpPolicyScope {
    # Ubicaciones de una directiva, en una línea
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Position = 0)][AllowNull()][object]$Policy)
    $m = [ordered]@{
        ExchangeLocation = 'Exchange'; SharePointLocation = 'SharePoint'; OneDriveLocation = 'OneDrive'; TeamsLocation = 'Teams'
        EndpointDlpLocation = 'Equipos (Endpoint)'; OnPremisesScannerDlpLocation = 'Repositorios locales'
        ThirdPartyAppDlpLocation = 'Aplicaciones de terceros'; PowerBIDlpLocation = 'Power BI'
    }
    $l = @(foreach ($k in $m.Keys) {
        $v = "$(Get-PavProp $Policy $k '')"
        if (-not $v -or $v -eq 'No') { continue }
        $e = "$(Get-PavProp $Policy "${k}Exception" '')"
        $d = if ($v -ne 'Todos') { if ($v.Length -gt 80) { " ($(@($v -split ';').Count) elementos)" } else { " ($v)" } } else { '' }
        if ($e -and $e -ne 'No') { $d += ' con exclusiones' }
        "$($m[$k])$d"
    })
    $app = "$(Get-PavProp $Policy 'AppLocations' '')"
    if ($app) { $l += $app }
    if ($l.Count) { return ($l -join ', ') }
    if ("$(Get-PavProp $Policy 'Workload' '')" -match 'Applications') { return 'Aplicaciones (el servicio no informó cuáles)' }
    return 'Sin ubicación informada'
}

function New-PavDlpRuleHtml {
    # Una regla: cuatro bloques y el detalle técnico plegado
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][object]$Rule, [Parameter(Mandatory)][object]$Summary)

    $s = $Summary
    $badges = New-PavBadge -Text $s.Effect -Type $s.Type
    if ("$(Get-PavProp $Rule 'Disabled' '')" -eq 'Sí') { $badges = (New-PavBadge -Text 'Deshabilitada' -Type Neutral) + $badges }
    if ($s.Severity) { $badges += New-PavBadge -Text "Severidad $($s.Severity.ToLower())" -Type $(switch ($s.Severity) { 'Alta' { 'Err' } 'Media' { 'Warn' } default { 'Neutral' } }) }

    $acc = @($s.Actions | ForEach-Object { "<div class='pav-r-ef'>$(New-PavBadge -Text $_.Text -Type $_.Type)<span>$(ConvertTo-PavHtml $_.Detail)</span></div>" }) +
           @($s.Other | ForEach-Object { "<p>$(ConvertTo-PavHtml $_)</p>" })
    $acc = if ($acc.Count) { $acc -join '' } else { "<p class='pav-r-none'>Ninguna restricción: solo registra la coincidencia.</p>" }

    $kv = { param($d) (@($d.Keys | ForEach-Object { "<p><b>$(ConvertTo-PavHtml $_):</b> $(ConvertTo-PavHtml "$($d[$_])")</p>" }) -join '') }
    $avi = if ($s.Notices.Count) { & $kv $s.Notices } else { "<p class='pav-r-none'>No avisa al usuario.</p>" }
    if ($s.Notifies -and $s.Silent) { $avi += "<p class='pav-r-none'>La directiva está en simulación sin avisos: el usuario todavía no los recibe.</p>" }

    # Detalle técnico: solo lo configurado; los textos largos ya se ven arriba
    $omitir = 'PSTypeName', 'PolicyName', 'RuleName', 'ConditionsHtml', 'ConditionsTree', 'AdvancedRuleRaw', 'SensitiveInfoTypes',
              'HasBlockingAction', 'BlockingSummary', 'NotifyPolicyTipCustomText', 'NotifyEmailCustomText'
    $props = [ordered]@{}
    foreach ($p in $Rule.PSObject.Properties) {
        if ($p.Name -in $omitir -or "$($p.Value)" -in '', 'No', 'None', 'NotSet') { continue }
        $props[$p.Name] = $p.Value
    }
    $json = "$(Get-PavProp $Rule 'AdvancedRuleRaw' '')"
    if ($json) { try { $json = $json | ConvertFrom-Json -ErrorAction Stop | ConvertTo-Json -Depth 30 } catch { Write-Verbose 'JSON original sin formato.' } }
    $tec = "<details class='pav-r-tec'><summary>Detalle técnico$(if ($json) { ' y JSON original' })</summary>$(New-PavPropList -Properties $props)$(if ($json) { "<pre class='pav-r-pre'>$(ConvertTo-PavHtml $json)</pre>" })</details>"

    return @"
<details class='pav-rule'><summary><b>$(ConvertTo-PavHtml $Rule.RuleName)</b><span class='pav-card-badges'>$badges</span></summary>
<div class='pav-r-flow'><section><h4>Si se cumple</h4>$(New-PavDlpConditionsHtml -Rule $Rule)</section>
<div class='pav-r-side'><section><h4>Entonces</h4>$acc</section><section><h4>Avisos al usuario</h4>$avi</section><section><h4>Alertas e informes</h4>$(& $kv $s.Alerting)</section></div></div>
$tec</details>
"@
}

function New-PavDlpPolicyRulesHtml {
<#
.SYNOPSIS
    Tarjeta de una directiva con la comparación de sus reglas y el detalle de
    cada una.
#>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$PolicyName,
        [Parameter()][AllowNull()][object]$Policy,
        [Parameter(Mandatory)][object[]]$Rule
    )
    $modo = "$(Get-PavProp $Policy 'Mode' '')"
    $sum  = @($Rule | ForEach-Object { Get-PavDlpRuleSummary -Rule $_ -Mode $modo })
    $n    = $Rule.Count

    $mb = switch -Regex ($modo) {
        '^Enable$'                 { New-PavBadge -Text 'En producción' -Type Ok; break }
        'TestWithoutNotifications' { New-PavBadge -Text 'Simulación' -Type Neutral; break }
        'Test|Audit'               { New-PavBadge -Text 'Simulación con avisos' -Type Warn }
        'Disable'                  { New-PavBadge -Text 'Deshabilitada' -Type Neutral }
        default                    { '' }
    }
    $nb = @($sum | Where-Object Blocks).Count
    $na = @($sum | Where-Object { $_.Notifies -or $_.Alerts }).Count
    $textos = @($sum.Effect | Select-Object -Unique)
    $mb += if ($textos.Count -eq 1) { New-PavBadge -Text $textos[0] -Type $sum[0].Type }
           elseif ($nb) { New-PavBadge -Text "$nb de $n $(if ($sum[0].Simulated) { 'bloquearían' } else { 'bloquean' })" -Type Err }
           else { New-PavBadge -Text "$na de $n avisan o alertan" -Type Info }

    $body = "<div class='pav-r-scope'><b>Dónde:</b> $(ConvertTo-PavHtml (Get-PavDlpPolicyScope $Policy))</div>"
    if ($n -gt 1 -and @($sum | ForEach-Object { "$($_.Effect)|$($_.ActionText)|$($_.NoticeText)|$($_.AlertText)" } | Select-Object -Unique).Count -eq 1) {
        $dif = @(Get-PavDlpRuleDifference -Rule $Rule)
        $extra = if ($dif.Count -eq 0) { ', y no se aprecian diferencias en lo que detectan' }
                 elseif ($dif.Count -eq 1) { ". Solo $(if ($dif[0] -match '^(los|las|otras) ') { 'cambian' } else { 'cambia' }) $($dif[0])" }
                 else { ". Cambian $(($dif | Select-Object -SkipLast 1) -join ', ') y $($dif[-1])" }
        $body += "<div class='pav-r-note'>Las $n reglas responden igual: mismas acciones y avisos$(ConvertTo-PavHtml $extra).</div>"
    }
    if ($n -gt 1) {
        $filas = for ($i = 0; $i -lt $n; $i++) {
            "<tr><td>$(ConvertTo-PavHtml $Rule[$i].RuleName)</td><td>$(ConvertTo-PavHtml (Get-PavDlpDetectText -Rule $Rule[$i]))</td><td>$(New-PavBadge -Text $sum[$i].Effect -Type $sum[$i].Type)</td><td>$(ConvertTo-PavHtml $(if ($sum[$i].Severity) { $sum[$i].Severity } else { '—' }))</td></tr>"
        }
        $body += "<div class='pav-table-wrap'><table class='pav-r-table'><tr><th>Regla</th><th>Detecta</th><th>Efecto</th><th>Severidad</th></tr>$($filas -join '')</table></div>"
    }
    $body += @(for ($i = 0; $i -lt $n; $i++) { New-PavDlpRuleHtml -Rule $Rule[$i] -Summary $sum[$i] }) -join "`n"

    New-PavHtmlCard -Title $PolicyName -Subtitle "$n regla(s)" -BadgesHtml $mb -BodyHtml $body -Expanded -FilterTags @{
        modo   = $(if ($modo -match 'Test|Audit') { 'sim' } elseif ($modo -eq 'Disable') { 'des' } else { 'prod' })
        efecto = $(if ($nb) { 'bloquea' } elseif ($na) { 'avisa' } else { 'detecta' })
    }
}

function Get-PavDlpRuleSheet {
<#
.SYNOPSIS
    Filas de resumen de las reglas DLP para Excel, con los mismos textos que
    el informe HTML.
#>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data)
    $dir = @{}
    foreach ($p in @($Data.Policies)) { $dir["$($p.Name)"] = $p }
    foreach ($r in @($Data.Rules)) {
        $p = $dir["$($r.PolicyName)"]
        $modo = "$(Get-PavProp $p 'Mode' '')"
        $s = Get-PavDlpRuleSummary -Rule $r -Mode $modo
        [pscustomobject]@{
            'Directiva' = $r.PolicyName; 'Regla' = $r.RuleName
            'Modo' = $(switch -Regex ($modo) { '^Enable$' { 'En producción' } 'TestWithoutNotifications' { 'Simulación'; break } 'Test|Audit' { 'Simulación con avisos' } 'Disable' { 'Deshabilitada' } default { $modo } })
            'Dónde' = Get-PavDlpPolicyScope $p
            'Efecto' = $s.Effect; 'Severidad' = $s.Severity
            'Detecta' = Get-PavDlpDetectText -Rule $r
            'Acciones' = $s.ActionText; 'Avisos al usuario' = $s.NoticeText; 'Alertas e informes' = $s.AlertText
            'Regla habilitada' = $(if ("$($r.Disabled)" -eq 'Sí') { 'No' } else { 'Sí' })
        }
    }
}
