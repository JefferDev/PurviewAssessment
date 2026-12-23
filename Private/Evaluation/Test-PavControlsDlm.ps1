# Evaluadores del dominio de ciclo de vida de los datos.

function New-PavDlmEmptyResult {
    # Comprobado que no hay nada que evaluar, el control no aplica: la ausencia
    # ya se informa en PAV-DLM-01 (directivas) o PAV-DLM-03 (etiquetas).
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][object]$Data, [switch]$Labels)
    if ($Labels) {
        if (@(Get-PavProp $Data 'RecordsScopeTags' @()).Count -gt 0) {
            return New-PavCtrlResult -Status NotApplicable -Evidence 'Las etiquetas de retención del tenant pertenecen a gestión de registros y se evalúan en ese dominio.'
        }
        return New-PavCtrlResult -Status NotApplicable -Evidence 'No hay etiquetas de retención que evaluar (ver PAV-DLM-03).'
    }
    if (@(@(Get-PavProp $Data 'RecordsScopePolicies' @()) | Where-Object { "$_" }).Count -gt 0) {
        return New-PavCtrlResult -Status NotApplicable -Evidence 'Las directivas de retención del tenant pertenecen a gestión de registros y se evalúan en ese dominio.'
    }
    $gap = Get-PavCollectionGap $Data 'Get-AppRetentionCompliancePolicy'
    if ($gap) { return New-PavGapResult -Gap $gap -Subject 'la configuración de las directivas de retención' }
    return New-PavCtrlResult -Status NotApplicable -Evidence 'No hay directivas de retención habilitadas que evaluar (ver PAV-DLM-01).'
}

function Test-PavCtrlDlm01 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    $p = @($Data.Policies)
    if ($p.Count -eq 0) {
        # Las directivas que publican etiquetas de registro se informan en RM.
        # Que no quede ninguna en este ámbito no significa que no haya retención.
        $rm = @(@(Get-PavProp $Data 'RecordsScopePolicies' @()) | Where-Object { "$_" })
        if ($rm.Count -gt 0) {
            $nombres = ($rm | Select-Object -First 4 | ForEach-Object { "'$_'" }) -join ', '
            $estado  = @(Get-PavProp $Data 'RecordsScopePolicyState' @())
            if ($estado.Count -eq 0) {
                return New-PavCtrlResult -Status RequiresValidation -EvidenceLevel NotDeterminable -Evidence "Las $($rm.Count) directivas de retención del tenant pertenecen al ámbito de gestión de registros: $nombres. Los datos no incluyen si están habilitadas."
            }
            $habRm = @($estado | Where-Object { "$($_.Enabled)" -in @('True', 'Sí') })
            if ($habRm.Count -eq 0) {
                return New-PavCtrlResult -Status NotImplemented -Evidence "Las $($rm.Count) directivas de retención del tenant, todas del ámbito de gestión de registros, están deshabilitadas: $nombres."
            }
            return New-PavCtrlResult -Status Implemented -Evidence "$($habRm.Count) de $($rm.Count) directivas de retención habilitadas, todas del ámbito de gestión de registros (se detallan en RM): $nombres."
        }
        $gap = Get-PavCollectionGap $Data 'Get-AppRetentionCompliancePolicy'
        if ($gap) { return New-PavGapResult -Gap $gap -Subject 'si existen directivas de retención; Get-RetentionCompliancePolicy no devolvió ninguna' }
        return New-PavCtrlResult -Status NotImplemented -Evidence 'No existen directivas de retención en el tenant.'
    }
    $hab = @($p | Where-Object { "$($_.Enabled)" -in @('True', 'Sí') })
    if ($hab.Count -eq 0) {
        return New-PavCtrlResult -Status NotImplemented -Evidence "Las $($p.Count) directivas de retención existentes están deshabilitadas."
    }
    return New-PavCtrlResult -Status Implemented -Evidence "$($hab.Count) de $($p.Count) directivas de retención habilitadas: $(($hab | Select-Object -First 4 | ForEach-Object { "'$($_.Name)'" }) -join ', ')."
}

function Test-PavCtrlDlm02 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    $locs = @($Data.PolicyLocations | Where-Object { "$($_.Coverage)" -ne 'No configurado' })
    if (@($Data.Policies).Count -eq 0) { return New-PavDlmEmptyResult -Data $Data }
    # Superficies evaluadas. Los canales privados de Teams NO se evalúan por
    # separado: desde su consolidación quedan cubiertos por la directiva de
    # mensajes de canal, y comprobarlos aparte produciría un falso negativo.
    $principales = 'Exchange', 'SharePoint', 'OneDrive', 'Teams Chat', 'Teams Channel', 'Grupos M365'
    $cubiertas = @(); $sin = @()
    foreach ($c in $principales) {
        if (@($locs | Where-Object { "$($_.Workload)" -eq $c }).Count -gt 0) { $cubiertas += $c } else { $sin += $c }
    }
    # Las directivas de Teams solo se leen con el cmdlet de aplicaciones: si no
    # respondió, su ausencia no puede afirmarse.
    $gap = Get-PavCollectionGap $Data 'Get-AppRetentionCompliancePolicy'
    if ($gap -and @($sin -match '^Teams').Count -gt 0) {
        $otras = @($sin -notmatch '^Teams')
        if ($otras.Count -eq 0) {
            return New-PavGapResult -Gap $gap -Subject "la retención de $($sin -join ' y '); sí la tienen $($cubiertas -join ', ')"
        }
        if ($cubiertas.Count -eq 0) {
            return New-PavGapResult -Gap $gap -Subject "la retención de Teams; sin alcance configurado en $($otras -join ', ')"
        }
        return New-PavCtrlResult -Status PartiallyImplemented -Evidence "Con retención: $($cubiertas -join ', '). Sin alcance configurado: $($otras -join ', '). Teams no pudo comprobarse: $gap."
    }
    # Teams se considera cubierto si alguna de sus dos superficies lo está;
    # se informa la que falte, sin contarla como carga descubierta completa.
    $teamsParcial = ($cubiertas -match '^Teams').Count -gt 0 -and ($sin -match '^Teams').Count -gt 0
    if ($cubiertas.Count -eq 0) {
        return New-PavCtrlResult -Status NotImplemented -Evidence "Ninguna de las cargas principales tiene directiva de retención con alcance configurado: $($principales -join ', ')."
    }
    if ($sin.Count -gt 0) {
        $nota = if ($teamsParcial) { ' Una de las dos superficies de Teams sí está cubierta.' } else { '' }
        return New-PavCtrlResult -Status PartiallyImplemented -Evidence "Con retención: $($cubiertas -join ', '). Sin alcance configurado: $($sin -join ', ').$nota"
    }
    return New-PavCtrlResult -Status Implemented -Evidence "Las $($principales.Count) superficies evaluadas tienen alcance de retención configurado: $($cubiertas -join ', ')."
}

function Test-PavCtrlDlm03 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    $t = @($Data.Tags)
    if ($t.Count -eq 0) {
        $rm = @(Get-PavProp $Data 'RecordsScopeTags' @())
        if ($rm.Count -gt 0) {
            return New-PavCtrlResult -Status Implemented -Evidence "$($rm.Count) etiqueta(s) de retención definidas, todas del ámbito de gestión de registros (se detallan en RM)."
        }
        return New-PavCtrlResult -Status NotImplemented -Evidence 'No existen etiquetas de retención definidas: la conservación no puede diferenciarse por tipo documental.'
    }
    return New-PavCtrlResult -Status Implemented -Evidence "$($t.Count) etiqueta(s) de retención definidas: $(($t | Select-Object -First 5 | ForEach-Object { "'$($_.Name)'" }) -join ', ')."
}

function Test-PavCtrlDlm04 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    $t = @($Data.Tags); $r = @($Data.Rules)
    if ($t.Count -eq 0 -and $r.Count -eq 0) { return New-PavDlmEmptyResult -Data $Data -Labels }
    $elimT = @($t | Where-Object { "$($_.RetentionAction)" -match 'elimin' })
    $elimR = @($r | Where-Object { "$($_.RetentionAction)" -match 'elimin' })
    $total = $elimT.Count + $elimR.Count
    if ($total -eq 0) {
        return New-PavCtrlResult -Status NotImplemented -Evidence "Ninguna de las $($t.Count) etiqueta(s) ni de las $($r.Count) regla(s) elimina contenido al vencer: la política solo conserva, sin cierre del ciclo de vida."
    }
    $ej = @(@($elimT | ForEach-Object { "'$($_.Name)'" }) + @($elimR | ForEach-Object { "'$($_.RuleName)'" })) | Select-Object -First 4
    return New-PavCtrlResult -Status Implemented -Evidence "$total elemento(s) eliminan contenido al vencer su periodo: $($ej -join ', ')."
}

function Test-PavCtrlDlm05 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    $p = @($Data.Policies | Where-Object { "$($_.Enabled)" -in @('True', 'Sí') })
    if ($p.Count -eq 0) { return New-PavDlmEmptyResult -Data $Data }
    $sim = @($p | Where-Object { "$($_.Mode)" -match 'Simulaci' })
    if ($sim.Count -eq $p.Count) {
        return New-PavCtrlResult -Status NotImplemented -Evidence "Las $($p.Count) directivas habilitadas operan en simulación: no conservan ni eliminan contenido."
    }
    if ($sim.Count -gt 0) {
        return New-PavCtrlResult -Status PartiallyImplemented -Evidence "$($sim.Count) de $($p.Count) directivas permanecen en simulación: $(($sim | Select-Object -First 4 | ForEach-Object { "'$($_.Name)'" }) -join ', ')."
    }
    return New-PavCtrlResult -Status Implemented -Evidence "Las $($p.Count) directivas habilitadas operan en modo de aplicación."
}

function Test-PavCtrlDlm06 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    $p = @($Data.Policies)
    if ($p.Count -eq 0) { return New-PavDlmEmptyResult -Data $Data }
    $ad = @($p | Where-Object { "$($_.IsAdaptivePolicy)" -in @('True', 'Sí') })
    if ($ad.Count -eq 0) {
        return New-PavCtrlResult -Status NotImplemented -Evidence "Ninguna de las $($p.Count) directivas usa ámbito adaptativo: el alcance debe mantenerse manualmente conforme cambia la organización."
    }
    if ($ad.Count -lt $p.Count) {
        return New-PavCtrlResult -Status PartiallyImplemented -Evidence "$($ad.Count) de $($p.Count) directivas usan ámbito adaptativo: $(($ad | Select-Object -First 4 | ForEach-Object { "'$($_.Name)'" }) -join ', ')."
    }
    return New-PavCtrlResult -Status Implemented -Evidence "Las $($p.Count) directivas usan ámbito adaptativo."
}

function Test-PavCtrlDlm07 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    $p = @($Data.Policies | Where-Object { "$($_.Enabled)" -in @('True', 'Sí') })
    if ($p.Count -eq 0) { return New-PavDlmEmptyResult -Data $Data }
    $lock = @($p | Where-Object { "$($_.RestrictiveRetention)" -in @('True', 'Sí') })
    if ($lock.Count -eq 0) {
        return New-PavCtrlResult -Status NotImplemented -Evidence "Ninguna de las $($p.Count) directivas habilitadas tiene bloqueo de preservación: pueden modificarse o eliminarse por un administrador."
    }
    return New-PavCtrlResult -Status Implemented -Evidence "$($lock.Count) de $($p.Count) directivas habilitadas tienen bloqueo de preservación: $(($lock | Select-Object -First 4 | ForEach-Object { "'$($_.Name)'" }) -join ', ')."
}

function Test-PavCtrlDlm08 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    $t = @($Data.Tags)
    if ($t.Count -eq 0) { return New-PavDlmEmptyResult -Data $Data -Labels }
    $porTipo = @($t | Group-Object RetentionType)
    $soloCreacion = @($t | Where-Object { "$($_.RetentionType)" -match 'creación|creacion' })
    $detalle = ($porTipo | ForEach-Object { "$($_.Name): $($_.Count)" }) -join '; '
    if ($soloCreacion.Count -eq $t.Count) {
        return New-PavCtrlResult -Status PartiallyImplemented -Evidence "Las $($t.Count) etiquetas computan su periodo desde la creación del contenido. Conviene verificar si algún tipo documental exige contar desde la última modificación, el etiquetado o un evento de negocio."
    }
    return New-PavCtrlResult -Status Implemented -Evidence "Los periodos se computan desde distintos hechos según el tipo documental: $detalle."
}

function Test-PavCtrlDlm09 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Data, [Parameter()][hashtable]$Options = @{})
    $p = @($Data.Policies)
    if ($p.Count -eq 0) { return New-PavDlmEmptyResult -Data $Data }
    $umbral = if ($Options.ContainsKey('StaleDays')) { [int]$Options.StaleDays } else { 365 }
    $hoy = Get-Date; $viejas = @(); $sinFecha = 0
    foreach ($x in $p) {
        $f = ConvertTo-PavDate $x.LastModifiedUtc
        if ($null -eq $f) { $sinFecha++; continue }
        $d = [int]($hoy - $f).TotalDays
        if ($d -gt $umbral) { $viejas += [pscustomobject]@{ Name = $x.Name; Days = $d } }
    }
    if ($sinFecha -eq $p.Count) { return New-PavCtrlResult -Status RequiresValidation -Evidence "No se pudo determinar la fecha de última modificación de las $($p.Count) directivas." }
    if ($viejas.Count -eq 0) { return New-PavCtrlResult -Status Implemented -Evidence "Las $($p.Count) directivas se han modificado dentro de los últimos $umbral días." }
    $st = if ($viejas.Count -eq $p.Count) { 'NotImplemented' } else { 'PartiallyImplemented' }
    return New-PavCtrlResult -Status $st -Evidence "$($viejas.Count) de $($p.Count) directivas superan $umbral días sin modificación: $(($viejas | Sort-Object Days -Descending | Select-Object -First 4 | ForEach-Object { "'$($_.Name)' ($($_.Days) d)" }) -join ', ')."
}
