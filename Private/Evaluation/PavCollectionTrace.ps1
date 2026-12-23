# Registro de recolección: qué cmdlets respondieron, cuáles faltaban en la
# sesión y cuáles fallaron.
#
# Una colección vacía puede significar "no existe" o "no se pudo leer". Los
# colectores toleran la ausencia de un cmdlet y siguen, de modo que sin este
# registro ambos casos llegan iguales al evaluador, que terminaba informando
# como brecha lo que era una falta de permisos.
#
# Estados:
#   Ok       El cmdlet respondió (con o sin elementos).
#   Missing  No está registrado en la sesión: rol insuficiente o función no
#            aprovisionada.
#   Failed   Se invocó y devolvió error.
#   Partial  Respondió para unos objetos y falló para otros.
#   Skipped  Omitido por parámetro.

function Set-PavTrace {
<#
.SYNOPSIS
    Anota en el registro de un colector el resultado de un cmdlet.
.PARAMETER Trace
    Diccionario ordenado del colector.
.PARAMETER Cmdlet
    Nombre del cmdlet consultado.
.PARAMETER State
    Ok | Missing | Failed | Partial | Skipped.
.PARAMETER Detail
    Mensaje de error o aclaración.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][System.Collections.IDictionary]$Trace,
        [Parameter(Mandatory, Position = 1)][string]$Cmdlet,
        [Parameter(Mandatory, Position = 2)][ValidateSet('Ok', 'Missing', 'Failed', 'Partial', 'Skipped')][string]$State,
        [Parameter(Position = 3)][AllowEmptyString()][string]$Detail = ''
    )
    $Trace[$Cmdlet] = [pscustomobject]@{
        PSTypeName = 'PurviewAssessment.CollectionTrace'
        Cmdlet     = $Cmdlet
        State      = $State
        Detail     = $Detail
    }
}

function Get-PavCollectionGap {
<#
.SYNOPSIS
    Explica por qué no puede afirmarse una ausencia; cadena vacía si los
    cmdlets indicados respondieron.
.DESCRIPTION
    Todo evaluador debe consultarla antes de emitir 'NotImplemented' o
    'NotApplicable' apoyándose en una colección vacía o incompleta.

    Los datos recolectados con versiones anteriores a 1.10.11 no llevan
    registro: en ese caso se devuelve cadena vacía y el evaluador se comporta
    como entonces.
.PARAMETER Data
    Objeto devuelto por el colector.
.PARAMETER Cmdlet
    Cmdlets de los que depende la afirmación.
.OUTPUTS
    [string]
#>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, Position = 0)][AllowNull()][object]$Data,
        [Parameter(Mandatory, Position = 1)][string[]]$Cmdlet
    )
    $registro = @(Get-PavProp $Data 'Collection' @())
    if ($registro.Count -eq 0) { return '' }

    $motivos = @(foreach ($c in $Cmdlet) {
        $r = @($registro | Where-Object { "$(Get-PavProp $_ 'Cmdlet' '')" -eq $c }) | Select-Object -First 1
        if ($null -eq $r) { continue }
        $detalle = "$(Get-PavProp $r 'Detail' '')"
        switch ("$(Get-PavProp $r 'State' '')") {
            'Missing' { "$c no está disponible en la sesión (rol insuficiente o función no aprovisionada)" }
            'Failed'  { "$c devolvió un error$(if ($detalle) { " ($detalle)" })" }
            'Partial' { "$c solo respondió en parte$(if ($detalle) { " ($detalle)" })" }
            'Skipped' { "$c se omitió por parámetro" }
        }
    })
    return ($motivos -join '; ')
}

function New-PavGapResult {
<#
.SYNOPSIS
    Veredicto 'Requiere validación' para una lectura que no se completó.
.PARAMETER Gap
    Motivo devuelto por Get-PavCollectionGap.
.PARAMETER Subject
    Qué no pudo comprobarse.
#>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Gap,
        [Parameter(Mandatory)][string]$Subject
    )
    New-PavCtrlResult -Status RequiresValidation -EvidenceLevel NotDeterminable -UnreliableReason "$Gap." `
        -Evidence "No pudo comprobarse $Subject. $Gap. Debe confirmarse en el portal o repetirse con una cuenta que tenga el rol necesario."
}

function Get-PavInterviewProblems {
<#
.SYNOPSIS
    Valida las respuestas de entrevista contra el catálogo y los estados
    admitidos; devuelve la lista de problemas (vacía si todo es correcto).
#>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][AllowNull()][hashtable]$Responses,
        [Parameter(Mandatory)][string[]]$ControlId
    )
    if ($null -eq $Responses) { return @() }
    $validos = 'Implemented', 'PartiallyImplemented', 'NotImplemented', 'RequiresValidation', 'NotApplicable'
    return @(foreach ($id in ($Responses.Keys | Sort-Object)) {
        if ($id -notin $ControlId) { "'$id' no existe en el catálogo"; continue }
        $st = Get-PavInterviewField $Responses[$id] 'Status'
        if ($st -notin $validos) { "'$id' declara el estado '$st' (admitidos: $($validos -join ', '))" }
    })
}

function Get-PavInterviewField {
    # La respuesta puede venir como hashtable o como objeto (p. ej. de un JSON)
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Position = 0)][AllowNull()][object]$Response,
        [Parameter(Position = 1)][string]$Name
    )
    if ($Response -is [System.Collections.IDictionary]) {
        if ($Response.Contains($Name)) { return "$($Response[$Name])" }
        return ''
    }
    return "$(Get-PavProp $Response $Name '')"
}

function Get-PavCustomSitInUse {
<#
.SYNOPSIS
    SIT personalizados citados en un conjunto de textos de reglas, por nombre
    o por GUID.
.PARAMETER Text
    Textos de las reglas.
.PARAMETER SitData
    Objeto de Get-PurviewSitData.
.OUTPUTS
    [pscustomobject] con Custom (total de SIT propios) y Used (nombres citados).
#>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Text,
        [Parameter()][AllowNull()][object]$SitData
    )
    # Acceso seguro: no toda fuente de SIT expone ambas propiedades, y bajo
    # StrictMode leer una inexistente aborta el evaluador entero.
    $custom = @(@(Get-PavProp $SitData 'Entities' @()) | ForEach-Object {
        [pscustomobject]@{ Name = "$(Get-PavProp $_ 'Name' '')"; Id = "$(Get-PavProp $_ 'Id' '')" }
    } | Where-Object { $_.Name -or $_.Id })

    $todo = $Text -join "`n"
    $usados = @(foreach ($c in $custom) {
        # IndexOf y no -like: un nombre con corchetes sería un comodín
        if (($c.Name -and $todo.IndexOf($c.Name, [StringComparison]::OrdinalIgnoreCase) -ge 0) -or
            ($c.Id   -and $todo.IndexOf($c.Id,   [StringComparison]::OrdinalIgnoreCase) -ge 0)) {
            if ($c.Name) { $c.Name } else { $c.Id }
        }
    })
    [pscustomobject]@{ Custom = $custom.Count; Used = @($usados | Select-Object -Unique) }
}

function ConvertTo-PavDate {
<#
.SYNOPSIS
    Convierte a fecha el valor de una propiedad; $null si no lo es.
.DESCRIPTION
    Una fecha nunca debe pasar por texto: PowerShell la escribe en formato
    invariante (mes/día) y [datetime]::TryParse la lee con la configuración
    regional del equipo. En español, 12/22/2026 no se reconoce y 11/02/2026
    pasa de noviembre a febrero sin dar error.
#>
    [CmdletBinding()]
    [OutputType([datetime])]
    param([Parameter(Position = 0)][AllowNull()][object]$Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return $Value }
    if ($Value -is [System.DateTimeOffset]) { return $Value.UtcDateTime }
    [datetime]$f = [datetime]::MinValue
    if ([datetime]::TryParse("$Value", [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$f)) { return $f }
    return $null
}

function Test-PavIrmTenantSetting {
<#
.SYNOPSIS
    Indica si un objeto de Get-InsiderRiskPolicy es la configuración del
    tenant que Microsoft crea al habilitar la función, y no una directiva.
#>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Position = 0)][AllowNull()][object]$Policy)
    return ("$(Get-PavProp $Policy 'Scenario' '')" -eq 'TenantSetting' -or
            "$(Get-PavProp $Policy 'Name' (Get-PavProp $Policy 'PolicyName' ''))" -like 'IRM_Tenant_Setting*')
}

function Test-PavFactoryItem {
<#
.SYNOPSIS
    Indica si un descriptor del plan de archivos o un tipo de evento es de los
    que Microsoft trae de fábrica: el servicio los devuelve sin autor.
#>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Position = 0)][AllowNull()][object]$Item)
    if ($null -eq $Item -or -not $Item.PSObject.Properties['CreatedBy']) { return $false }
    return [string]::IsNullOrWhiteSpace("$($Item.CreatedBy)")
}
