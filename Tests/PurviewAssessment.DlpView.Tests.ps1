#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
# Vista de reglas DLP y correcciones de veredicto de 1.10.12.

BeforeAll {
    $script:ModuleRoot = Split-Path -Parent $PSScriptRoot
    Get-Module PurviewAssessment -All | Remove-Module -Force -ErrorAction SilentlyContinue
    Import-Module (Join-Path $ModuleRoot 'PurviewAssessment.psd1') -Force -ErrorAction Stop
    function script:Get-Veredicto {
        param([hashtable]$Data, [string]$Id)
        (Invoke-PurviewControlEvaluation -Data $Data).Results | Where-Object Id -eq $Id
    }
}

Describe 'Efecto de una regla en una sola etiqueta' {
    It '<Caso> -> <Esperado>' -ForEach @(
        @{ Caso = 'nada';                 Modo = 'Enable'; R = @{};                                                Esperado = 'Solo detecta' }
        @{ Caso = 'avisa';                Modo = 'Enable'; R = @{ NotifyUser = 'Owner' };                          Esperado = 'Detecta y avisa' }
        @{ Caso = 'aviso de Endpoint';    Modo = 'Enable'; R = @{ NotifyEndpointUser = 'NotificationTitle=default:X' }; Esperado = 'Detecta y avisa' }
        @{ Caso = 'alerta';               Modo = 'Enable'; R = @{ GenerateAlert = 'true' };                        Esperado = 'Detecta y alerta' }
        @{ Caso = 'informe de incidente'; Modo = 'Enable'; R = @{ GenerateIncidentReport = 'SiteAdmin' };          Esperado = 'Detecta y alerta' }
        @{ Caso = 'avisa y alerta';       Modo = 'Enable'; R = @{ NotifyUser = 'Owner'; GenerateAlert = 'true' };  Esperado = 'Detecta, avisa y alerta' }
        @{ Caso = 'bloquea';              Modo = 'Enable'; R = @{ BlockAccess = 'Sí' };                            Esperado = 'Bloquea' }
        @{ Caso = 'bloquea y todo';       Modo = 'Enable'; R = @{ EndpointRestrictions = 'Print: Block'; NotifyUser = 'Owner'; GenerateAlert = 'true' }; Esperado = 'Bloquea, avisa y alerta' }
        @{ Caso = 'solo advierte';        Modo = 'Enable'; R = @{ EndpointRestrictions = 'Print: Warn' };          Esperado = 'Advierte' }
        @{ Caso = 'solo audita';          Modo = 'Enable'; R = @{ EndpointRestrictions = 'Print: Audit' };         Esperado = 'Solo detecta' }
        @{ Caso = 'simulación muda';      Modo = 'TestWithoutNotifications'; R = @{ BlockAccess = 'Sí'; NotifyUser = 'Owner' }; Esperado = 'Bloquearía y avisaría' }
        @{ Caso = 'simulación con avisos'; Modo = 'TestWithNotifications';   R = @{ BlockAccess = 'Sí'; NotifyUser = 'Owner' }; Esperado = 'Bloquearía y avisa' }
    ) {
        InModuleScope PurviewAssessment -Parameters @{ R = $R; M = $Modo; E = $Esperado } {
            param($R, $M, $E)
            (Get-PavDlpRuleSummary -Rule ([pscustomobject]$R) -Mode $M).Effect | Should -Be $E
        }
    }
}

Describe 'Condiciones legibles' {
    It 'instancias: <Min>/<Max> -> <Esperado>' -ForEach @(
        @{ Min = 1; Max = -1; Esperado = '1 o más' }, @{ Min = 21; Max = 49; Esperado = '21 a 49' }
        @{ Min = 50; Max = $null; Esperado = '50 o más' }, @{ Min = 1; Max = 1; Esperado = '1' }
    ) {
        InModuleScope PurviewAssessment -Parameters @{ A = $Min; B = $Max; E = $Esperado } {
            param($A, $B, $E) Format-PavDlpCount ([pscustomobject]@{ Mincount = $A; Maxcount = $B }) | Should -Be $E
        }
    }
    It 'muestra el operador entre grupos y dentro de cada uno' {
        InModuleScope PurviewAssessment {
            $mk = { param($entre) '{"Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Operator":"' + $entre + '","Groups":[
                {"Name":"A","Operator":"And","Sensitivetypes":[{"Name":"SSN"},{"Name":"Tarjeta"}]},{"Name":"B","Operator":"Or","Sensitivetypes":[{"Name":"IBAN"},{"Name":"SWIFT"}]}]}]}]}}' }
            foreach ($c in @{ Op = 'Or'; T = 'O' }, @{ Op = 'And'; T = 'Y' }) {
                $h = New-PavDlpConditionsHtml -Rule ([pscustomobject]@{ AdvancedRuleRaw = (& $mk $c.Op) })
                $h | Should -Match "pav-r-join'><span>$($c.T)</span>"
                $h | Should -Match 'Todos estos 2 tipos'
                $h | Should -Match 'Cualquiera de estos 2 tipos'
            }
            Mock Write-PavLog { }
            $t = (ConvertFrom-PavAdvancedRule (& $mk 'Or')).ConditionsTree
            $t | Should -Match "Grupo 'A' \(AND\)"
            $t | Should -Match '(?m)^\s+OR$'
        }
    }
    It 'resume muchas parejas como combinaciones, sin perder ninguna' {
        InModuleScope PurviewAssessment {
            $g = @(1..6 | ForEach-Object { '{"Name":"G' + $_ + '","Operator":"And","Sensitivetypes":[{"Name":"Dato' + $_ + '"},{"Name":"Otro"}]}' }) -join ','
            $h = New-PavDlpConditionsHtml -Rule ([pscustomobject]@{ AdvancedRuleRaw = '{"Condition":{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Operator":"Or","Groups":[' + $g + ']}]}}' })
            $h | Should -Match 'Cualquiera de estas 6 combinaciones'
            1..6 | ForEach-Object { $h | Should -Match "Dato$_" }
        }
    }
    It 'excepciones, etiquetas, ámbito externo y clasificador sin nombre' {
        InModuleScope PurviewAssessment {
            $j = '{"Condition":{"Operator":"And","SubConditions":[{"ConditionName":"AccessScope","Value":"NotInOrganization"},
                {"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Operator":"And","Groups":[{"Name":"D","Operator":"Or","Labels":[{"Name":"Confidencial"}],"Sensitivetypes":[{"Id":"dcbada08","Classifiertype":"MLModel"}]}]}]},
                {"Operator":"Not","SubConditions":[{"ConditionName":"SentTo","Value":["a@x.com"]}]}]}}'
            $h = New-PavDlpConditionsHtml -Rule ([pscustomobject]@{ AdvancedRuleRaw = $j })
            $h = [System.Net.WebUtility]::HtmlDecode($h)
            $h | Should -Match 'personas externas a la organización'
            $h | Should -Match 'Confidencial'
            $h | Should -Match 'Clasificador entrenable \(dcbada08\)'
            $h | Should -Match 'Excepto si.*Destinatario.*a@x.com'
        }
    }
    It 'regla clásica: condiciones y excepciones desde las propiedades' {
        InModuleScope PurviewAssessment {
            $h = New-PavDlpConditionsHtml -Rule ([pscustomobject]@{ AdvancedRuleRaw = ''; SensitiveInfoTypes = 'IBAN | Mincount:2 | Confidencelevel:High'
                SenderDomainIs = 'externo.com'; DocumentIsPasswordProtected = 'No'; ExceptIfSentTo = 'jefe@x.com' })
            $h = [System.Net.WebUtility]::HtmlDecode($h)
            $h | Should -Match 'IBAN'; $h | Should -Match '2 o más'; $h | Should -Match 'Dominio del remitente.*externo.com'
            $h | Should -Match 'Excepto si.*jefe@x.com'
            $h | Should -Not -Match 'contraseña'
        }
    }
    It 'codifica el contenido del tenant' {
        InModuleScope PurviewAssessment {
            $r = [pscustomobject]@{ PolicyName = '<b>P'; RuleName = '<script>x</script>'; AdvancedRuleRaw = '{"Condition":{"ConditionName":"SubjectContainsWords","Value":["<img src=x>"]}}'
                NotifyPolicyTipCustomText = '<i>hola'; NotifyUser = 'Owner'; SensitiveInfoTypes = ''; SensitivityLabels = '' }
            $h = New-PavDlpPolicyRulesHtml -PolicyName $r.PolicyName -Policy $null -Rule $r
            $h | Should -Not -Match '<script>x|<img src|<i>hola|<b>P'
        }
    }
}

Describe 'Informe DLP completo' {
    It 'agrupa por directiva en su orden, compara reglas y lee la ubicación de Copilot' {
        InModuleScope PurviewAssessment {
            Mock Write-PavLog { }; Mock Assert-PavConnection { }
            function Get-DlpCompliancePolicy { [CmdletBinding()] param()
                [pscustomobject]@{ Name = 'Zeta'; Enabled = $true; Mode = 'Enable'; ExchangeLocation = 'All' }
                [pscustomobject]@{ Name = 'Copilot'; Enabled = $true; Mode = 'TestWithoutNotifications'
                    Locations = '[{"Workload":"Applications","Location":"470f2276-e011-4e9d-a6ec-20768be3a4b0","Inclusions":[{"Type":"Tenant","Identity":"All"}]}]' } }
            function Get-DlpComplianceRule { [CmdletBinding()] param($Policy)
                foreach ($s in 'Low', 'High') { [pscustomobject]@{ Name = "$Policy-$s"; ParentPolicyName = $Policy; Disabled = $false; ReportSeverityLevel = $s; NotifyUser = 'Owner'
                    EndpointDlpRestrictions = @(@{ Setting = 'CloudEgress'; Value = 'Audit'; cloudEgressGroup = @(@{ groupId = 'g-77' }) }) } } }
            $d = Get-PurviewDlpData
            ($d.Policies | Where-Object Name -eq 'Copilot').AppLocations | Should -Be 'Microsoft 365 Copilot'
            $d.Rules[0].EndpointDlpRestrictions | Should -Match 'groupId=g-77'
            $h = [System.Net.WebUtility]::HtmlDecode((New-PavDlpSections -Data $d)[1].Html)
            $h.IndexOf('Zeta-Low') | Should -BeLessThan $h.IndexOf('Copilot-Low')
            $h | Should -Match 'Las 2 reglas responden igual.*Solo cambia la severidad\.'
            $h | Should -Match 'Detecta y avisa<'
            $h | Should -Match 'Detecta y avisaría<'
            $h | Should -Match 'data-modo="sim"'
            $f = @(Get-PavDlpRuleSheet -Data $d)
            $f.Count | Should -Be 4
            $f[0].Efecto | Should -Be 'Detecta y avisa'
            $f[2].Modo   | Should -Be 'Simulación'
        }
    }
    It 'una sección vacía distingue sin elementos, sin permisos y con error' {
        InModuleScope PurviewAssessment {
            (New-PavHtmlSection -Id a -Title T -Source ([pscustomobject]@{ X = 1 })).Html | Should -Match 'no devolvió elementos'
            $g = [pscustomobject]@{ Collection = @([pscustomobject]@{ Cmdlet = 'Get-X'; State = 'Missing'; Detail = '' }) }
            [System.Net.WebUtility]::HtmlDecode((New-PavHtmlSection -Id a -Title T -Source $g).Html) | Should -Match 'Get-X no está disponible'
            (New-PavHtmlSection -Id a -Title T).Html | Should -Match 'no fue evaluada'
        }
    }
    It 'las fechas no dependen del idioma del equipo' {
        InModuleScope PurviewAssessment {
            New-PavPropList -Properties ([ordered]@{ F = [datetime]'2026-12-02T10:10:29' }) | Should -Match '2026-12-02 10:10'
        }
    }
}

Describe 'Fechas con configuración regional española' {
    BeforeAll { InModuleScope PurviewAssessment { Mock Write-PavLog { } }; $script:Cul = [cultureinfo]::CurrentCulture }
    AfterEach { [cultureinfo]::CurrentCulture = $script:Cul }
    It 'reconoce el día mayor que 12 y no invierte día y mes' {
        [cultureinfo]::CurrentCulture = 'es-CO'
        InModuleScope PurviewAssessment {
            ConvertTo-PavDate ([datetime]::new(2026, 11, 2)) | Should -Be ([datetime]::new(2026, 11, 2))
            (ConvertTo-PavDate '2026-12-22T15:12:24').Day   | Should -Be 22
            ConvertTo-PavDate 'texto' | Should -BeNullOrEmpty
        }
        $l = [pscustomobject]@{ Labels = @([pscustomobject]@{ DisplayName = 'A'; WhenChangedUTC = (Get-Date).Date.AddDays(-1) }); Policies = @(); AutoLabelPolicies = @(); AutoLabelRules = @() }
        (Get-Veredicto @{ MIP = $l } 'PAV-MIP-10').Status | Should -Be 'Implemented'
    }
}

Describe 'Veredictos que contaban lo que no protege' {
    BeforeAll {
        InModuleScope PurviewAssessment { Mock Write-PavLog { } }
        function script:New-DlpModo {
            param([string]$Modo, [string]$Sev = 'Low', [string]$Alerta = '', [string]$Bloqueo = 'No')
            [pscustomobject]@{
                Policies = @([pscustomobject]@{ Name = 'P'; Enabled = $true; Mode = $Modo; WhenChanged = Get-Date; Workload = ''; Comment = ''
                    ExchangeLocation = 'Todos'; SharePointLocation = 'Todos'; OneDriveLocation = 'Todos'; TeamsLocation = 'Todos'; EndpointDlpLocation = 'Todos' })
                Rules = @([pscustomobject]@{ PolicyName = 'P'; RuleName = 'R'; Disabled = 'No'; SensitiveInfoTypes = 'U.S. Social Security Number (SSN)'; ConditionsTree = ''
                    AppRestrictions = ''; ReportSeverityLevel = $Sev; GenerateAlert = $Alerta; HasBlockingAction = $Bloqueo }) }
        }
    }
    It 'DLP en simulación es como máximo parcial: <Id>' -ForEach @(@{ Id = 'PAV-DLP-02' }, @{ Id = 'PAV-DLP-06' }, @{ Id = 'PAV-DLP-07' }) {
        (Get-Veredicto @{ DLP = (New-DlpModo 'TestWithoutNotifications' -Bloqueo 'Sí') } $Id).Status | Should -Be 'PartiallyImplemented'
        (Get-Veredicto @{ DLP = (New-DlpModo 'Enable' -Bloqueo 'Sí') } $Id).Status                   | Should -Be 'Implemented'
    }
    It 'PAV-DLP-09 exige que las reglas de severidad alta alerten' {
        $d = New-DlpModo 'Enable' -Sev 'High'
        $d.Rules += New-DlpModo 'Enable' -Alerta 'true' | ForEach-Object Rules
        (Get-Veredicto @{ DLP = $d } 'PAV-DLP-09').Status | Should -Be 'PartiallyImplemented'
        (Get-Veredicto @{ DLP = (New-DlpModo 'Enable' -Sev 'High' -Alerta 'true') } 'PAV-DLP-09').Status | Should -Be 'Implemented'
    }
    It 'la configuración del tenant de IRM no es una directiva' {
        $p = { param($n, $e) [pscustomobject]@{ Name = $n; Enabled = $true; Scenario = $e; PolicyCategory = ''; InScopeTimeSpanDays = 30; HistoricTimeSpanDays = 90 } }
        $d = [pscustomobject]@{ Policies = @(& $p 'IRM_Tenant_Setting_x' 'TenantSetting'); Health = @([pscustomobject]@{ PolicyName = 'IRM_Tenant_Setting_x'; HealthStatus = 'Healthy'; ValidationIssues = '' }); Indicators = @(); ExtensibleIndicators = @() }
        (Get-Veredicto @{ IRM = $d } 'PAV-IRM-01').Status | Should -Be 'NotImplemented'
        foreach ($i in 2..5) { (Get-Veredicto @{ IRM = $d } "PAV-IRM-0$i").Status | Should -Be 'NotApplicable' }
        $d.Policies += & $p 'Fugas' 'LeakOfInformation'
        (Get-Veredicto @{ IRM = $d } 'PAV-IRM-01').Status | Should -Be 'Implemented'
    }
    It 'los elementos de fábrica de RM solo cuentan si se usan' {
        $x = { param($t, $n, $a) [pscustomobject]@{ Type = $t; Name = $n; CreatedBy = $a; HasCitationDetail = $true } }
        $d = [pscustomobject]@{ FilePlanProperties = @((& $x 'Department' 'Finance' ''), (& $x 'Citation' 'SOX' '')); Events = @(); RecordTags = @(); RetentionLabels = @()
            EventTypes = @([pscustomobject]@{ Name = 'Employee activity'; CreatedBy = ''; LinkedLabelCount = 0 }) }
        foreach ($i in '03', '04', '06') { (Get-Veredicto @{ RM = $d } "PAV-RM-$i").Status | Should -Be 'NotImplemented' -Because $i }
        (Get-Veredicto @{ RM = $d } 'PAV-RM-07').Status | Should -Be 'NotApplicable'
        $d.RetentionLabels = @([pscustomobject]@{ Name = 'L'; Department = 'Finance'; Citation = 'SOX' })
        $d.EventTypes[0].LinkedLabelCount = 1
        foreach ($i in '03', '04', '06', '07') { (Get-Veredicto @{ RM = $d } "PAV-RM-$i").Status | Should -Be 'Implemented' -Because $i }
    }
    It 'sin directivas, los controles dependientes de CC y DLM no aplican' {
        $cc = [pscustomobject]@{ Policies = @(); Rules = @() }
        $dl = [pscustomobject]@{ Policies = @(); PolicyLocations = @(); Rules = @(); Tags = @(); RecordsScopeTags = @(); RecordsScopePolicies = @() }
        foreach ($i in 2..7) { (Get-Veredicto @{ CC = $cc } "PAV-CC-0$i").Status | Should -Be 'NotApplicable' -Because "CC-0$i" }
        foreach ($i in 2, 4, 5, 6, 7, 8, 9) { (Get-Veredicto @{ DLM = $dl } "PAV-DLM-0$i").Status | Should -Be 'NotApplicable' -Because "DLM-0$i" }
    }
    It 'PAV-MIP-03 cita solo etiquetas con cifrado' {
        $l = { param($n, $e) [pscustomobject]@{ DisplayName = $n; Priority = 1; HasEncryption = $e; HasContentMarking = $true; WhenChangedUTC = Get-Date } }
        $d = [pscustomobject]@{ Labels = @((& $l 'Pública' $false), (& $l 'Secreta' $true)); Policies = @(); AutoLabelPolicies = @(); AutoLabelRules = @() }
        (Get-Veredicto @{ MIP = $d } 'PAV-MIP-03').Evidence | Should -Not -Match 'Pública'
    }
    It 'eDiscovery: que el cmdlet exija un caso no es un fallo' {
        InModuleScope PurviewAssessment {
            Mock Assert-PavConnection { }; Mock Start-Sleep { }
            function Get-ComplianceCase { [CmdletBinding()] param($CaseType) }
            function Get-CaseHoldPolicy { [CmdletBinding()] param($Case, [switch]$DistributionDetail) throw '|...ErrorMustSpecifyCaseOrPolicyException|To retrieve a case hold policy, please specify a policy or a case id.' }
            ((Get-PurviewEdsData).Collection | Where-Object Cmdlet -eq 'Get-CaseHoldPolicy').State | Should -Be 'Ok'
        }
    }
}

Describe 'Los hallazgos solo están en el informe de evaluación' {
    It 'ningún exportador de assessment los escribe' {
        foreach ($f in 'Export-PurviewRmReport', 'Export-PurviewAuditReport', 'Invoke-PurviewAssessment') {
            Get-Content (Join-Path $ModuleRoot "Public/$f.ps1") -Raw | Should -Not -MatchExactly 'Hallazgos' -Because $f
        }
    }
}

Describe 'En qué se diferencian las reglas de una directiva' {
    It '<Caso>' -ForEach @(
        @{ Caso = 'instancias y severidad'; A = 'S | Mincount:1 | Maxcount:20 | Confidencelevel:High'; B = 'S | Mincount:21 | Maxcount:49 | Confidencelevel:High'; SA = 'Low'; SB = 'High'; E = 'la cantidad de instancias|la severidad' }
        @{ Caso = 'solo instancias';        A = 'S | Mincount:1 | Confidencelevel:High';  B = 'S | Mincount:9 | Confidencelevel:High';   SA = 'Low'; SB = 'Low';  E = 'la cantidad de instancias' }
        @{ Caso = 'solo confianza';         A = 'S | Mincount:1 | Confidencelevel:High';  B = 'S | Mincount:1 | Confidencelevel:Low';    SA = 'Low'; SB = 'Low';  E = 'el nivel de confianza' }
        @{ Caso = 'tipos';                  A = 'S | Mincount:1 | Confidencelevel:High';  B = 'T | Mincount:1 | Confidencelevel:High';   SA = 'Low'; SB = 'Low';  E = 'los tipos de información sensible' }
        @{ Caso = 'solo severidad';         A = 'S | Mincount:1';                         B = 'S | Mincount:1';                          SA = 'Low'; SB = 'High'; E = 'la severidad' }
        @{ Caso = 'sin máximo es igual que -1'; A = 'S | Mincount:1';                     B = 'S | Mincount:1 | Maxcount:-1';            SA = 'Low'; SB = 'Low';  E = '' }
        @{ Caso = 'el orden no cuenta';     A = "S | Mincount:1`nT | Mincount:1";         B = "T | Mincount:1`nS | Mincount:1";          SA = 'Low'; SB = 'Low';  E = '' }
    ) {
        InModuleScope PurviewAssessment -Parameters @{ A = $A; B = $B; SA = $SA; SB = $SB; E = $E } {
            param($A, $B, $SA, $SB, $E)
            $mk = { param($n, $x, $s, $raw) [pscustomobject]@{ RuleName = $n; SensitiveInfoTypes = $x; SensitivityLabels = ''; ReportSeverityLevel = $s; AdvancedRuleRaw = $raw
                ConditionsTree = $(if ($raw) { "AND:`n  ContentContainsSensitiveInformation:`n      Grupo 'G_$n' (OR):`n" + ((@($x -split "`n") | ForEach-Object { "      [G_$n] $_" }) -join "`n") } else { '' }) } }
            foreach ($raw in '', '{}') {
                (@(Get-PavDlpRuleDifference -Rule (& $mk 'a' $A $SA $raw), (& $mk 'b' $B $SB $raw)) -join '|') | Should -Be $E
            }
        }
    }
    It 'detecta una condición o un operador distinto' {
        InModuleScope PurviewAssessment {
            $mk = { param($dom, $op) [pscustomobject]@{ SensitiveInfoTypes = 'S | Mincount:1'; ReportSeverityLevel = 'Low'; SenderDomainIs = $dom; AdvancedRuleRaw = $(if ($op) { '{}' } else { '' }); ConditionsTree = $(if ($op) { "Grupo 'x' ($op):`n[x] S | Mincount:1" } else { '' }) } }
            Get-PavDlpRuleDifference -Rule (& $mk 'a.com'), (& $mk 'b.com')       | Should -Be 'otras condiciones'
            Get-PavDlpRuleDifference -Rule (& $mk '' 'OR'), (& $mk '' 'AND')      | Should -Be 'otras condiciones'
        }
    }
    It 'nombra Copilot aunque llegue con su nombre interno' {
        InModuleScope PurviewAssessment {
            Resolve-PavDlpAppLocation '[{"Workload":"Applications","Location":"x","LocationDisplayName":"Copilot.M365"}]' | Should -Be 'Microsoft 365 Copilot'
            Resolve-PavDlpAppLocation '[{"Workload":"Applications","Location":"Copilot.M365"}]' | Should -Be 'Microsoft 365 Copilot'
        }
    }
    It 'PAV-DLP-07 es parcial con un solo bloqueo en producción entre varias directivas' {
        InModuleScope PurviewAssessment { Mock Write-PavLog { } }
        $d = [pscustomobject]@{ Policies = @(1..4 | ForEach-Object { [pscustomobject]@{ Name = "P$_"; Enabled = $true; Mode = 'Enable' } })
            Rules = @(1..4 | ForEach-Object { [pscustomobject]@{ PolicyName = "P$_"; RuleName = "R$_"; Disabled = 'No'; HasBlockingAction = $(if ($_ -eq 1) { 'Sí' } else { 'No' }) } }) }
        (Get-Veredicto @{ DLP = $d } 'PAV-DLP-07').Status | Should -Be 'PartiallyImplemented'
        $d.Rules[0].HasBlockingAction = 'No'
        (Get-Veredicto @{ DLP = $d } 'PAV-DLP-07').Status | Should -Be 'NotImplemented'
    }
}

Describe 'Los productos se nombran en inglés' {
    It 'ni el catálogo ni los informes usan el nombre traducido' {
        $es = 'Prevención de pérdida de datos|Gestión de registros|Cumplimiento de comunicaciones|directivas de riesgo interno|Descubrimiento electrónico|Gobierno de IA'
        foreach ($f in Get-ChildItem (Join-Path $ModuleRoot 'Public'), (Join-Path $ModuleRoot 'Private'), (Join-Path $ModuleRoot 'Controls') -Recurse -File -Include *.ps1, *.psd1) {
            $txt = (Get-Content $f.FullName -Raw) -replace '(?s)<#.*?#>', '' -replace '(?m)^\s*#.*$', ''
            $txt | Should -Not -Match $es -Because $f.Name
        }
    }
}
