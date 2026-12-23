# Evaluadores del dominio DLP. Mismo contrato que el resto: reciben -Data y
# -Options, devuelven Status + Evidence citando objetos y valores concretos.

function ConvertTo-PavCategoryText {
<#
.SYNOPSIS
    Normaliza un nombre para compararlo por palabras completas.
.DESCRIPTION
    Minúsculas, sin acentos, con los signos convertidos en espacios y las
    palabras unidas por mayúsculas separadas: 'T-PII-RFCFisico' pasa a
    't pii rfc fisico', y 'DriversLicenseUS' a 'drivers license us'.
#>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Position = 0)][AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    # Sin acentos: descomponer y descartar las marcas diacríticas
    $t = $Text.Normalize([Text.NormalizationForm]::FormD) -replace '\p{Mn}', ''
    $t = $t -replace "['\u2019]", ''
    $t = $t -creplace '(?<=[a-z0-9])(?=[A-Z])', ' ' -creplace '(?<=[A-Z])(?=[A-Z][a-z])', ' '
    return ($t.ToLowerInvariant() -replace '[^a-z0-9]+', ' ').Trim()
}

function Get-PavDlpSitCategory {
<#
.SYNOPSIS
    Clasifica el texto de un tipo de información sensible en una categoría
    de dato regulado, por coincidencia de términos habituales.
.DESCRIPTION
    Se usa para determinar si el conjunto de reglas cubre datos personales,
    financieros o de salud. La clasificación es indicativa: nombra la
    categoría probable, y la evidencia siempre cita la regla concreta para
    que el consultor pueda contrastarla.

    Compara palabras completas, admitiendo el plural. Buscar fragmentos daba
    coincidencias falsas: 'ife' en 'Life', 'nie' en 'Daniel', 'pci' en 'spci'.
.PARAMETER ExtraTerms
    Términos propios del tenant por categoría. También se comparan como
    palabra completa; un asterisco final admite cualquier terminación
    ('derechohab*').
.OUTPUTS
    [string[]] categorías detectadas: PII, Financiero, Salud.
#>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Position = 0)][AllowNull()][AllowEmptyString()][string]$Text,
        # Términos adicionales por categoría, para tenants cuya nomenclatura no
        # coincida con la habitual: @{ PII = @('titular','beneficiario') }
        [Parameter(Position = 1)][hashtable]$ExtraTerms = @{}
    )

    $t = ConvertTo-PavCategoryText $Text
    if (-not $t) { return @() }

    # Escritos ya normalizados: minúsculas, sin acentos ni signos
    $terminos = [ordered]@{
        PII = @(
            'pii', 'cedula', 'curp', 'rfc', 'ine', 'ife', 'pasaporte', 'passport', 'dni', 'nie', 'cpf', 'rut'
            'social security', 'social insurance', 'ssn', 'nss', 'seguro social', 'population registry'
            'national id', 'national identity', 'identity card', 'identity number', 'identification'
            'tarjeta de identidad', 'documento de identidad', 'taxpayer', 'date of birth', 'fecha de nacimiento', 'full name'
            'licencia de conducir', 'driver license', 'drivers license', 'driving license'
            'nomina', 'payroll', 'employee', 'empleado', 'personal data', 'datos personales'
            'telefono', 'phone number', 'physical address', 'home address', 'postal address', 'domicilio'
        )
        Financiero = @(
            'pci', 'credit card', 'debit card', 'debit', 'p card', 'pcard', 'tarjeta de credito', 'tarjeta credito'
            'tarjeta de debito', 'tarjeta debito', 'tarjeta bancaria', 'numero de tarjeta', 'numero tarjeta'
            'iban', 'swift', 'clabe', 'bank account', 'cuenta bancaria', 'aba routing', 'routing number', 'routing'
            'financial', 'financier*', 'payment', 'pago', 'factura', 'invoice', 'contable'
        )
        Salud = @(
            'phi', 'ephi', 'hipaa', 'health*', 'salud', 'medic*', 'diagnos*', 'patient', 'paciente', 'clinic*'
            'incapacidad', 'disease', 'enfermedad', 'enfermedades', 'lab test'
        )
    }

    return @(foreach ($cat in $terminos.Keys) {
        $lista = @($terminos[$cat])
        if ($ExtraTerms.ContainsKey($cat)) { $lista += @($ExtraTerms[$cat]) }
        foreach ($k in $lista) {
            $abierto = "$k".EndsWith('*')
            $n = ConvertTo-PavCategoryText "$k"
            if (-not $n) { continue }
            $fin = if ($abierto) { '' } else { '(s|es)?\b' }
            if ($t -match "\b$n$fin") { $cat; break }
        }
    })
}

function Get-PavDlpRuleSits {
    # Texto consolidado de SITs de una regla (árbol avanzado o condición clásica)
    [CmdletBinding()]
    param([Parameter(Position = 0)][object]$Rule)
    $s = "$(Get-PavProp $Rule 'SensitiveInfoTypes' '')"
    if (-not $s) { $s = "$(Get-PavProp $Rule 'ConditionsTree' '')" }
    return $s
}

function Test-PavDlpSimulated {
    # Directiva en simulación o auditoría. Si no se encuentra, se asume en
    # producción para no rebajar un control por falta de datos.
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][AllowEmptyString()][string]$PolicyName)
    $p = @(@(Get-PavProp $Data 'Policies' @()) | Where-Object { "$(Get-PavProp $_ 'Name' '')" -eq $PolicyName }) | Select-Object -First 1
    return ("$(Get-PavProp $p 'Mode' '')" -match 'Test|Audit')
}

function Test-PavCtrlDlp01 {
    # SIT personalizados en uso dentro de las reglas.
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})

    $rules = @($Data.Rules)
    if ($rules.Count -eq 0) { return New-PavCtrlResult -Status RequiresValidation -Evidence 'No se recolectaron reglas DLP.' }

    $conSit = @($rules | Where-Object { Get-PavDlpRuleSits $_ })

    $gap = Get-PavCollectionGap $Data 'Get-DlpComplianceRule'
    if ($conSit.Count -eq 0) {
        if ($gap) { return New-PavGapResult -Gap $gap -Subject 'si las reglas DLP usan tipos de información sensible' }
        return New-PavCtrlResult -Status NotImplemented -Evidence "Ninguna de las $($rules.Count) reglas DLP declara tipos de información sensible como condición."
    }
    # Los SIT se citan por nombre o por GUID según cómo se construyera la regla
    $sitData = if ($Options.ContainsKey('SitData')) { $Options.SitData } else { $null }
    $cruce   = Get-PavCustomSitInUse -Text @($conSit | ForEach-Object { Get-PavDlpRuleSits $_ }) -SitData $sitData
    if ($cruce.Custom -eq 0) {
        return New-PavCtrlResult -Status RequiresValidation -Evidence "$($conSit.Count) de $($rules.Count) reglas usan tipos de información sensible, pero no se recolectó el catálogo de SIT personalizados (carga SIT) para confirmar si son propios de la organización."
    }
    $usados = @($cruce.Used)
    if ($usados.Count -eq 0) {
        if ($gap) { return New-PavGapResult -Gap $gap -Subject 'si los SIT personalizados participan en las reglas DLP' }
        return New-PavCtrlResult -Status NotImplemented -Evidence "Las reglas DLP solo emplean tipos integrados: ninguno de los $($cruce.Custom) SIT personalizados del tenant participa en las condiciones de detección."
    }
    return New-PavCtrlResult -Status Implemented -Evidence "$($usados.Count) de $($cruce.Custom) SIT personalizados participan en las reglas DLP: $(($usados | Select-Object -First 6) -join ', ')."
}

function Test-PavCtrlDlpCategoria {
    # Motor común de PAV-DLP-02/03/04
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Data,
        [Parameter(Mandatory)][string]$Categoria,
        [Parameter()][switch]$Condicional,
        [Parameter()][hashtable]$Options = @{}
    )
    $rules = @($Data.Rules)
    if ($rules.Count -eq 0) { return New-PavCtrlResult -Status RequiresValidation -Evidence 'No se recolectaron reglas DLP.' }

    $extra = if ($Options -and $Options.ContainsKey('CategoryTerms')) { $Options.CategoryTerms } else { @{} }
    # Nombre de los SIT propios que la regla cite solo por GUID
    $nombrePorId = @{}
    if ($Options.ContainsKey('SitData')) {
        foreach ($e in @(Get-PavProp $Options.SitData 'Entities' @())) {
            $id = "$(Get-PavProp $e 'Id' '')"
            if ($id) { $nombrePorId[$id] = "$(Get-PavProp $e 'Name' '')" }
        }
    }
    $match = @()
    $porNombre = @()
    $clasificadas = 0
    foreach ($r in $rules) {
        # Solo cuentan los tipos de información sensible de la regla. Su nombre
        # expresa una intención, no lo que detecta: sirve de pista, no de prueba.
        $txt = "$(Get-PavProp $r 'SensitiveInfoTypes' '')"
        foreach ($m in [regex]::Matches($txt, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}')) {
            if ($nombrePorId.ContainsKey($m.Value)) { $txt += " ; $($nombrePorId[$m.Value])" }
        }
        $cats = @(Get-PavDlpSitCategory $txt $extra)
        if ($cats.Count -gt 0) { $clasificadas++ }
        if ($cats -contains $Categoria) { $match += $r }
        elseif (@(Get-PavDlpSitCategory "$($r.RuleName) ; $($r.PolicyName)" $extra) -contains $Categoria) { $porNombre += $r }
    }
    if ($match.Count -gt 0) {
        $ejemplos = ($match | Select-Object -First 4 | ForEach-Object { "'$($_.PolicyName)' → '$($_.RuleName)'" }) -join '; '
        $activas = @($match | Where-Object { "$($_.Disabled)" -ne 'Sí' })
        if ($activas.Count -eq 0) {
            return New-PavCtrlResult -Status PartiallyImplemented -Evidence "Se detectaron $($match.Count) regla(s) para datos de tipo $Categoria, pero todas están deshabilitadas: $ejemplos."
        }
        # Una directiva en simulación detecta pero no protege
        $prod = @($activas | Where-Object { -not (Test-PavDlpSimulated -Data $Data -PolicyName $_.PolicyName) })
        $sim  = $activas.Count - $prod.Count
        if ($prod.Count -eq 0) {
            return New-PavCtrlResult -Status PartiallyImplemented -Evidence "$sim regla(s) cubren datos de tipo $Categoria, pero todas pertenecen a directivas en simulación: $ejemplos."
        }
        $ejemplos = ($prod | Select-Object -First 4 | ForEach-Object { "'$($_.PolicyName)' → '$($_.RuleName)'" }) -join '; '
        $nota = if ($sim -gt 0) { " Otras $sim están en simulación." } else { '' }
        return New-PavCtrlResult -Status Implemented -Evidence "$($prod.Count) regla(s) en producción cubren datos de tipo ${Categoria}: $ejemplos.$nota"
    }
    if ($porNombre.Count -gt 0) {
        return New-PavCtrlResult -Status RequiresValidation -Evidence "$($porNombre.Count) regla(s) sugieren por su nombre datos de tipo $Categoria, pero sus tipos de información sensible no permiten confirmarlo: $(($porNombre | Select-Object -First 4 | ForEach-Object { "'$($_.PolicyName)' → '$($_.RuleName)'" }) -join '; '). Debe revisarse qué detectan, o ampliarse el diccionario con -CategoryTerms."
    }
    # Si NINGUNA regla del tenant pudo clasificarse en categoría alguna, la
    # nomenclatura no es interpretable por el diccionario: afirmar que no hay
    # cobertura seria un hallazgo falso.
    if ($clasificadas -eq 0) {
        return New-PavCtrlResult -Status RequiresValidation -Evidence "No fue posible determinar la categoría de dato de ninguna de las $($rules.Count) reglas a partir de su nomenclatura (los tipos de información sensible del tenant no emplean términos reconocibles). La cobertura de datos de tipo $Categoria debe confirmarse con el cliente, o ampliarse el diccionario de términos con -CategoryTerms."
    }
    if ($Condicional) {
        return New-PavCtrlResult -Status RequiresValidation -Evidence "No se detectaron reglas orientadas a datos de tipo $Categoria en las $($rules.Count) reglas evaluadas. Debe confirmarse con el cliente si la organización trata este tipo de dato; de no hacerlo, el control no aplica."
    }
    $gap = Get-PavCollectionGap $Data 'Get-DlpComplianceRule'
    if ($gap) { return New-PavGapResult -Gap $gap -Subject "si hay reglas para datos de tipo $Categoria" }
    return New-PavCtrlResult -Status NotImplemented -Evidence "Ninguna de las $($rules.Count) reglas DLP evaluadas cubre datos de tipo $Categoria."
}

function Test-PavCtrlDlp02 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    Test-PavCtrlDlpCategoria -Data $Data -Categoria 'PII' -Options $Options
}

function Test-PavCtrlDlp03 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    Test-PavCtrlDlpCategoria -Data $Data -Categoria 'Financiero' -Options $Options
}

function Test-PavCtrlDlp04 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    # Condicional: la ausencia no es incumplimiento si el negocio no trata datos de salud
    Test-PavCtrlDlpCategoria -Data $Data -Categoria 'Salud' -Condicional -Options $Options
}

function Test-PavCtrlDlp05 {
    # Modo de aplicación frente a modo de prueba.
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})

    $pols = @($Data.Policies | Where-Object { "$($_.Enabled)" -eq 'True' })
    if ($pols.Count -eq 0) {
        # El detalle omite las deshabilitadas salvo con -IncludeDisabled
        $total = [math]::Max(@($Data.Policies).Count, @(Get-PavProp $Data 'Inventory' @()).Count)
        if ($total -eq 0) { return New-PavCtrlResult -Status RequiresValidation -Evidence 'No se recolectaron directivas DLP.' }
        return New-PavCtrlResult -Status NotImplemented -Evidence "Ninguna de las $total directivas DLP está habilitada."
    }
    $enforce = @($pols | Where-Object { "$($_.Mode)" -eq 'Enable' })
    $test    = @($pols | Where-Object { "$($_.Mode)" -match 'Test|Audit' })

    if ($enforce.Count -eq 0) {
        return New-PavCtrlResult -Status NotImplemented -Evidence "Las $($pols.Count) directivas habilitadas operan en modo de prueba o auditoría, sin aplicar restricción alguna: $(($test | Select-Object -First 5 | ForEach-Object { "'$($_.Name)' [$($_.Mode)]" }) -join ', ')."
    }
    if ($test.Count -gt 0) {
        return New-PavCtrlResult -Status PartiallyImplemented -Evidence "$($enforce.Count) de $($pols.Count) directivas habilitadas aplican restricciones; $($test.Count) permanecen en prueba o auditoría: $(($test | Select-Object -First 5 | ForEach-Object { "'$($_.Name)'" }) -join ', ')."
    }
    return New-PavCtrlResult -Status Implemented -Evidence "Las $($enforce.Count) directivas habilitadas operan en modo de aplicación."
}

function Test-PavCtrlDlp06 {
    # Cobertura por carga de trabajo.
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})

    $pols = @($Data.Policies | Where-Object { "$($_.Enabled)" -eq 'True' })
    if ($pols.Count -eq 0) { return New-PavCtrlResult -Status RequiresValidation -Evidence 'No hay directivas DLP habilitadas que evaluar.' }

    $cargas = [ordered]@{
        'Exchange'   = 'ExchangeLocation'
        'SharePoint' = 'SharePointLocation'
        'OneDrive'   = 'OneDriveLocation'
        'Teams'      = 'TeamsLocation'
        'Endpoint'   = 'EndpointDlpLocation'
    }
    $cubiertas = @(); $sin = @(); $soloSim = @()
    foreach ($c in $cargas.GetEnumerator()) {
        $conCarga = @($pols | Where-Object { $v = "$(Get-PavProp $_ $c.Value '')"; $v -and $v -ne 'No' })
        $enProd   = @($conCarga | Where-Object { "$($_.Mode)" -notmatch 'Test|Audit' })
        if ($enProd.Count -gt 0) { $cubiertas += "$($c.Key) ($($enProd.Count))" }
        elseif ($conCarga.Count -gt 0) { $soloSim += $c.Key }
        else { $sin += $c.Key }
    }
    if ($soloSim.Count -gt 0) {
        $partes = @()
        if ($cubiertas.Count -gt 0) { $partes += "En producción: $($cubiertas -join ', ')" }
        $partes += "Solo en simulación: $($soloSim -join ', ')"
        if ($sin.Count -gt 0) { $partes += "Sin directiva habilitada: $($sin -join ', ')" }
        return New-PavCtrlResult -Status PartiallyImplemented -Evidence "$($partes -join '. ')."
    }
    if ($cubiertas.Count -eq 0) {
        return New-PavCtrlResult -Status NotImplemented -Evidence "Las $($pols.Count) directivas habilitadas no declaran ubicación en ninguna de las cargas evaluadas."
    }
    if ($sin.Count -gt 0) {
        $sev = if ($sin -contains 'Exchange') { 'Alta' } else { 'Media' }
        return New-PavCtrlResult -Status PartiallyImplemented -Severity $sev -Evidence "Cubiertas: $($cubiertas -join ', '). Sin directiva habilitada: $($sin -join ', ')."
    }
    return New-PavCtrlResult -Status Implemented -Evidence "Las cinco cargas evaluadas tienen al menos una directiva en producción: $($cubiertas -join ', ')."
}

function Test-PavCtrlDlp07 {
    # Acciones de bloqueo o restricción.
    #
    # La unidad de medida es la DIRECTIVA, no la regla. Un diseño maduro de DLP
    # estratifica las reglas por confianza (por ejemplo _High / _Medium / _Low):
    # el escalón de alta confianza bloquea y los inferiores notifican o auditan.
    # Medir el porcentaje de reglas con bloqueo penalizaría ese diseño correcto.
    #
    # El bloqueo se reconoce en cualquiera de sus formas: BlockAccess en cargas
    # de Microsoft 365, restricciones de punto de conexión (impresión, USB,
    # portapapeles), restricciones de aplicaciones —incluidas las que atajan el
    # envío de contenido a Copilot— cuarentena o cifrado.
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})

    $rules = @($Data.Rules | Where-Object { "$($_.Disabled)" -ne 'Sí' })
    if ($rules.Count -eq 0) { return New-PavCtrlResult -Status RequiresValidation -Evidence 'No hay reglas DLP activas que evaluar.' }

    $tieneBloqueo = {
        param($r)
        if ("$(Get-PavProp $r 'HasBlockingAction' '')" -eq 'Sí') { return $true }
        # Compatibilidad con datos recolectados antes de v1.5.1
        return (
            "$(Get-PavProp $r 'BlockAccess' '')" -in @('Sí', 'True') -or
            "$(Get-PavProp $r 'RestrictBrowserAccess' '')" -in @('Sí', 'True') -or
            "$(Get-PavProp $r 'Quarantine' '')" -in @('Sí', 'True') -or
            [bool]"$(Get-PavProp $r 'EncryptRMSTemplate' '')" -or
            [bool]"$(Get-PavProp $r 'EndpointBlockedActions' '')" -or
            [bool]"$(Get-PavProp $r 'AppBlockedActions' '')"
        )
    }

    $configurado = @($rules | Where-Object { & $tieneBloqueo $_ })
    # El bloqueo de una directiva en simulación no llega a aplicarse
    $conBloqueo  = @($configurado | Where-Object { -not (Test-PavDlpSimulated -Data $Data -PolicyName $_.PolicyName) })
    $enSim       = $configurado.Count - $conBloqueo.Count
    $notaSim     = if ($enSim -gt 0) { " Otras $enSim tienen el bloqueo configurado en una directiva en simulación." } else { '' }
    if ($configurado.Count -gt 0 -and $conBloqueo.Count -eq 0) {
        return New-PavCtrlResult -Status PartiallyImplemented -Evidence "$enSim de $($rules.Count) reglas activas tienen acciones de bloqueo, pero todas pertenecen a directivas en simulación y no se aplican."
    }
    if ($conBloqueo.Count -eq 0) {
        return New-PavCtrlResult -Status NotImplemented -Evidence "Ninguna de las $($rules.Count) reglas activas aplica bloqueo, restricción de punto de conexión o de aplicaciones, cuarentena ni cifrado: la detección no impide la acción del usuario."
    }

    # Cobertura por directiva: se considera cubierta si tiene al menos un
    # escalón de bloqueo entre sus reglas activas.
    $porDirectiva = @($rules | Group-Object PolicyName)
    $cubiertas = @($porDirectiva | Where-Object { @($_.Group | Where-Object { $_ -in $conBloqueo }).Count -gt 0 })
    $sinCubrir = @($porDirectiva | Where-Object { $_ -notin $cubiertas })

    $ejemplos = ($conBloqueo | Select-Object -First 4 | ForEach-Object {
        $m = "$(Get-PavProp $_ 'BlockingSummary' '')"
        if (-not $m) { $m = 'bloqueo' }
        "'$($_.RuleName)' ($m)"
    }) -join '; '

    if ($sinCubrir.Count -eq 0) {
        return New-PavCtrlResult -Status Implemented -Evidence "Las $($porDirectiva.Count) directivas con reglas activas tienen al menos un escalón de bloqueo. $($conBloqueo.Count) de $($rules.Count) reglas aplican restricción. Ejemplos: $ejemplos."
    }

    $pct = [math]::Round(($cubiertas.Count / $porDirectiva.Count) * 100)
    $listaSin = ($sinCubrir | Select-Object -First 6 | ForEach-Object { "'$($_.Name)'" }) -join ', '
    # Con al menos un bloqueo en producción el control existe, aunque sea poco:
    # 'NotImplemented' queda para cuando no hay ninguno
    return New-PavCtrlResult -Status PartiallyImplemented -Evidence "$($cubiertas.Count) de $($porDirectiva.Count) directivas con reglas activas ($pct%) aplican bloqueo en algún escalón; $($conBloqueo.Count) de $($rules.Count) reglas lo aplican. Ejemplos con bloqueo: $ejemplos. Directivas sin bloqueo efectivo: $listaSin.$notaSim"
}

function Test-PavCtrlDlp08 {
    # Notificación al usuario.
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})

    $rules = @($Data.Rules | Where-Object { "$($_.Disabled)" -ne 'Sí' })
    if ($rules.Count -eq 0) { return New-PavCtrlResult -Status RequiresValidation -Evidence 'No hay reglas DLP activas que evaluar.' }

    $notif = @($rules | Where-Object { "$(Get-PavProp $_ 'NotifyUser' '')" -or "$(Get-PavProp $_ 'NotifyEndpointUser' '')" })
    $tip   = @($rules | Where-Object { "$(Get-PavProp $_ 'NotifyPolicyTipCustomText' '')" })

    if ($notif.Count -eq 0) {
        return New-PavCtrlResult -Status NotImplemented -Evidence "Ninguna de las $($rules.Count) reglas activas notifica al usuario cuando su acción vulnera la directiva."
    }
    if ($tip.Count -eq 0) {
        return New-PavCtrlResult -Status PartiallyImplemented -Evidence "$($notif.Count) de $($rules.Count) reglas notifican al usuario, pero ninguna personaliza el texto de la sugerencia de directiva, que es lo que explica al usuario qué hacer."
    }
    return New-PavCtrlResult -Status Implemented -Evidence "$($notif.Count) de $($rules.Count) reglas notifican al usuario y $($tip.Count) personalizan el texto de la sugerencia de directiva."
}

function Test-PavCtrlDlp09 {
    # Alertas e informes de incidente.
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})

    $rules = @($Data.Rules | Where-Object { "$($_.Disabled)" -ne 'Sí' })
    if ($rules.Count -eq 0) { return New-PavCtrlResult -Status RequiresValidation -Evidence 'No hay reglas DLP activas que evaluar.' }

    $alert = @($rules | Where-Object { "$(Get-PavProp $_ 'GenerateAlert' '')" })
    $inc   = @($rules | Where-Object { "$(Get-PavProp $_ 'GenerateIncidentReport' '')" })
    $sev   = @($rules | Where-Object { "$(Get-PavProp $_ 'ReportSeverityLevel' '')" })

    if ($alert.Count -eq 0 -and $inc.Count -eq 0) {
        return New-PavCtrlResult -Status NotImplemented -Evidence "Ninguna de las $($rules.Count) reglas activas genera alertas ni informes de incidente."
    }
    # Lo que debe avisar a un administrador son las reglas de severidad alta;
    # si ninguna la declara, se espera que avise al menos la mitad.
    $avisan  = @($rules | Where-Object { $_ -in $alert -or $_ -in $inc })
    $altas   = @($rules | Where-Object { "$(Get-PavProp $_ 'ReportSeverityLevel' '')" -match '^(High|Alta)$' })
    $calladas = @($altas | Where-Object { $_ -notin $avisan })
    if ($calladas.Count -gt 0) {
        return New-PavCtrlResult -Status PartiallyImplemented -Evidence "$($calladas.Count) de $($altas.Count) reglas de severidad alta no generan alerta ni informe de incidente: $(($calladas | Select-Object -First 4 | ForEach-Object { "'$($_.RuleName)'" }) -join ', '). En total avisan $($avisan.Count) de $($rules.Count) reglas activas."
    }
    if ($altas.Count -eq 0 -and $avisan.Count * 2 -lt $rules.Count) {
        return New-PavCtrlResult -Status PartiallyImplemented -Evidence "Solo $($avisan.Count) de $($rules.Count) reglas activas generan alerta o informe de incidente, y ninguna declara severidad alta."
    }
    return New-PavCtrlResult -Status Implemented -Evidence "$($alert.Count) de $($rules.Count) reglas activas generan alerta, $($inc.Count) generan informe de incidente y $($sev.Count) declaran nivel de severidad."
}

function Test-PavCtrlDlp10 {
    # Higiene del inventario: directivas inertes u obsoletas.
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})

    # Inventory incluye las deshabilitadas, que el detalle omite por defecto y
    # que son justamente las que este control debe señalar.
    $pols = @(Get-PavProp $Data 'Inventory' @())
    if ($pols.Count -eq 0) { $pols = @($Data.Policies) }
    if ($pols.Count -eq 0) { return New-PavCtrlResult -Status RequiresValidation -Evidence 'No se recolectaron directivas DLP.' }

    $umbral = if ($Options.ContainsKey('StaleDays')) { [int]$Options.StaleDays } else { 365 }
    $hoy = Get-Date
    $deshabilitadas = @($pols | Where-Object { "$($_.Enabled)" -ne 'True' })
    $obsoletas = @()
    foreach ($p in $pols) {
        $f = ConvertTo-PavDate $p.WhenChanged
        if ($null -eq $f) { continue }
        $dias = [int]($hoy - $f).TotalDays
        if ($dias -gt $umbral) { $obsoletas += [pscustomobject]@{ Name = $p.Name; Days = $dias; Enabled = $p.Enabled } }
    }
    $inertes = @($deshabilitadas | Where-Object { $o = $_; $obsoletas | Where-Object { $_.Name -eq $o.Name } })

    if ($deshabilitadas.Count -eq 0 -and $obsoletas.Count -eq 0) {
        return New-PavCtrlResult -Status Implemented -Evidence "Las $($pols.Count) directivas están habilitadas y se han modificado dentro de los últimos $umbral días."
    }
    $detalle = @()
    if ($deshabilitadas.Count) { $detalle += "$($deshabilitadas.Count) deshabilitada(s): $(($deshabilitadas | Select-Object -First 5 | ForEach-Object { "'$($_.Name)'" }) -join ', ')" }
    if ($obsoletas.Count) { $detalle += "$($obsoletas.Count) sin modificar en más de $umbral días: $(($obsoletas | Sort-Object Days -Descending | Select-Object -First 5 | ForEach-Object { "'$($_.Name)' ($($_.Days) d)" }) -join ', ')" }

    # Deshabilitada y obsoleta a la vez: inventario inerte, el caso más severo
    if ($inertes.Count -gt 0) {
        return New-PavCtrlResult -Status NotImplemented -Severity 'Media' -Evidence "$($inertes.Count) directiva(s) están deshabilitadas y sin mantenimiento, por lo que figuran en el inventario sin aportar protección. $($detalle -join '. ')."
    }
    return New-PavCtrlResult -Status PartiallyImplemented -Evidence ($detalle -join '. ')
}
