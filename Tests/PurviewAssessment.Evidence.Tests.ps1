#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
# Regla de evidencia: ningún control afirma lo que no se pudo comprobar.
#
# Cada control se prueba distinguiendo "no existe" de "no se pudo leer", que
# es donde la evaluación producía veredictos falsos (corregido en 1.10.11).

BeforeAll {
    $script:ModuleRoot = Split-Path -Parent $PSScriptRoot
    Get-Module PurviewAssessment -All | Remove-Module -Force -ErrorAction SilentlyContinue
    Import-Module (Join-Path $ModuleRoot 'PurviewAssessment.psd1') -Force -ErrorAction Stop

    function script:Get-Veredicto {
        param([hashtable]$Data, [string]$Id)
        (Invoke-PurviewControlEvaluation -Data $Data).Results | Where-Object Id -eq $Id
    }
    function script:New-Traza {
        param([string]$Cmdlet, [string]$State, [string]$Detail = '')
        [pscustomobject]@{ Cmdlet = $Cmdlet; State = $State; Detail = $Detail }
    }
    function script:New-DatosVacios {
        # Cargas sin elementos; el registro indica si los cmdlets respondieron
        param([string]$Carga, [string]$State)
        $c = switch ($Carga) {
            'RM'    { 'Get-ComplianceTag', 'Get-ComplianceRetentionEventType', 'Get-FilePlanPropertyDepartment', 'Get-FilePlanPropertyCategory',
                      'Get-FilePlanPropertySubCategory', 'Get-FilePlanPropertyAuthority', 'Get-FilePlanPropertyCitation', 'Get-FilePlanPropertyReferenceId' }
            'AUDIT' { 'Get-UnifiedAuditLogRetentionPolicy' }
            'EDS'   { 'Get-ComplianceCase', 'Get-CaseHoldPolicy' }
            'MIP'   { 'Get-AutoSensitivityLabelPolicy', 'Get-AutoSensitivityLabelRule' }
        }
        $reg = @($c | ForEach-Object { New-Traza $_ $State })
        switch ($Carga) {
            'RM'    { [pscustomobject]@{ FilePlanProperties = @(); EventTypes = @(); Events = @(); RecordTags = @(); Collection = $reg } }
            'AUDIT' { [pscustomobject]@{ RetentionPolicies = @(); Collection = $reg
                        Status = [pscustomobject]@{ UnifiedAuditLogIngestion = 'Habilitada'; IngestionNote = ''; MailboxAuditing = 'Habilitada' } } }
            'EDS'   { [pscustomobject]@{ Cases = @(); HoldPolicies = @(); Searches = @(); Collection = $reg } }
            'MIP'   { [pscustomobject]@{ Labels = @(); Policies = @(); AutoLabelPolicies = @(); AutoLabelRules = @(); Collection = $reg } }
        }
    }
}

Describe 'Colección vacía: ausencia comprobada frente a lectura fallida' {
    BeforeAll { InModuleScope PurviewAssessment { Mock Write-PavLog { } } }

    It '<Id>: cmdlet <State> -> <Esperado>' -ForEach @(
        foreach ($c in @(
            @{ Carga = 'MIP';   Id = 'PAV-MIP-07'; Ok = 'NotImplemented' }
            @{ Carga = 'MIP';   Id = 'PAV-MIP-08'; Ok = 'NotApplicable' }
            @{ Carga = 'MIP';   Id = 'PAV-MIP-09'; Ok = 'NotImplemented' }
            @{ Carga = 'RM';    Id = 'PAV-RM-01';  Ok = 'NotImplemented' }
            @{ Carga = 'RM';    Id = 'PAV-RM-02';  Ok = 'NotApplicable' }
            @{ Carga = 'RM';    Id = 'PAV-RM-03';  Ok = 'NotImplemented' }
            @{ Carga = 'RM';    Id = 'PAV-RM-04';  Ok = 'NotImplemented' }
            @{ Carga = 'RM';    Id = 'PAV-RM-05';  Ok = 'NotApplicable' }
            @{ Carga = 'RM';    Id = 'PAV-RM-06';  Ok = 'NotImplemented' }
            @{ Carga = 'RM';    Id = 'PAV-RM-07';  Ok = 'NotApplicable' }
            @{ Carga = 'RM';    Id = 'PAV-RM-08';  Ok = 'NotApplicable' }
            @{ Carga = 'RM';    Id = 'PAV-RM-09';  Ok = 'NotApplicable' }
            @{ Carga = 'AUDIT'; Id = 'PAV-AUD-03'; Ok = 'NotImplemented' }
            @{ Carga = 'AUDIT'; Id = 'PAV-AUD-04'; Ok = 'NotApplicable' }
            @{ Carga = 'AUDIT'; Id = 'PAV-AUD-05'; Ok = 'NotApplicable' }
            @{ Carga = 'AUDIT'; Id = 'PAV-AI-06';  Ok = 'PartiallyImplemented' }
            # eDiscovery solo devuelve lo visible para la cuenta: vacío nunca prueba ausencia
            @{ Carga = 'EDS';   Id = 'PAV-EDS-01'; Ok = 'RequiresValidation' }
            @{ Carga = 'EDS';   Id = 'PAV-EDS-02'; Ok = 'RequiresValidation' }
            @{ Carga = 'EDS';   Id = 'PAV-EDS-03'; Ok = 'RequiresValidation' }
            @{ Carga = 'EDS';   Id = 'PAV-EDS-04'; Ok = 'RequiresValidation' }
            @{ Carga = 'EDS';   Id = 'PAV-AI-07';  Ok = 'RequiresValidation' }
        )) {
            @{ Carga = $c.Carga; Id = $c.Id; State = 'Ok';      Esperado = $c.Ok }
            @{ Carga = $c.Carga; Id = $c.Id; State = 'Missing'; Esperado = 'RequiresValidation' }
            @{ Carga = $c.Carga; Id = $c.Id; State = 'Failed';  Esperado = 'RequiresValidation' }
        }
    ) {
        $r = Get-Veredicto -Data @{ $Carga = (New-DatosVacios $Carga $State) } -Id $Id
        $r.Status | Should -Be $Esperado
        if ($State -ne 'Ok') {
            $r.EvidenceLevel | Should -Be 'NotDeterminable'
            $r.Evidence      | Should -Match 'Get-'      # nombra el cmdlet que faltó
        }
    }

    It 'los datos de versiones anteriores, sin registro, se evalúan sin error' {
        $d = New-DatosVacios 'RM' 'Ok'; $d.PSObject.Properties.Remove('Collection')
        (Get-Veredicto -Data @{ RM = $d } -Id 'PAV-RM-01').Status | Should -Be 'NotImplemented'
    }
}

Describe 'Colectores: registro de los cmdlets que no responden' {
    It 'eDiscovery, auditoría y RM anotan los cmdlets ausentes' {
        InModuleScope PurviewAssessment {
            Mock Write-PavLog { }; Mock Assert-PavConnection { }
            Mock Get-Command { $null }
            foreach ($d in (Get-PurviewEdsData), (Get-PurviewAuditData -SkipFindings), (Get-PurviewRmData -SkipFindings)) {
                @($d.Collection).Count | Should -BeGreaterThan 0
                @($d.Collection.State | Sort-Object -Unique) | Should -Be 'Missing'
            }
        }
    }
    It 'un cmdlet que devuelve error queda como Failed con su mensaje' {
        InModuleScope PurviewAssessment {
            Mock Write-PavLog { }; Mock Assert-PavConnection { }
            function Get-ComplianceCase { [CmdletBinding()] param($CaseType) throw 'Acceso denegado' }
            Mock Get-Command { $true } -ParameterFilter { $Name -eq 'Get-ComplianceCase' }
            Mock Get-Command { $null } -ParameterFilter { $Name -ne 'Get-ComplianceCase' }
            $t = (Get-PurviewEdsData).Collection | Where-Object Cmdlet -eq 'Get-ComplianceCase'
            $t.State  | Should -Be 'Failed'
            $t.Detail | Should -Match 'Acceso denegado'
        }
    }
}

Describe 'Ciclo de vida: retención gestionada desde registros' {
    BeforeAll {
        InModuleScope PurviewAssessment { Mock Write-PavLog { } }
        function script:New-Dlm {
            param($Estado, $Tags = @(), $Pol = @(), $Loc = @(), $Reg = @())
            [pscustomobject]@{ Policies = $Pol; PolicyLocations = $Loc; Rules = @(); Tags = @(); RecordsScopeTags = $Tags
                RecordsScopePolicies = @($Estado | ForEach-Object { $_.Name }); RecordsScopePolicyState = @($Estado); Collection = $Reg }
        }
    }
    It 'no afirma que falte retención si las directivas son de registros' {
        $d = New-Dlm -Estado @([pscustomobject]@{ Name = 'Serie A'; Enabled = $true; Mode = 'Enforce' }) -Tags @(1, 2)
        (Get-Veredicto @{ DLM = $d } 'PAV-DLM-01').Status   | Should -Be 'Implemented'
        (Get-Veredicto @{ DLM = $d } 'PAV-DLM-01').Evidence | Should -Match 'Serie A'
        (Get-Veredicto @{ DLM = $d } 'PAV-DLM-03').Status   | Should -Be 'Implemented'
    }
    It 'sí la señala si esas directivas están deshabilitadas' {
        $d = New-Dlm -Estado @([pscustomobject]@{ Name = 'Serie A'; Enabled = $false; Mode = 'Enforce' })
        (Get-Veredicto @{ DLM = $d } 'PAV-DLM-01').Status | Should -Be 'NotImplemented'
    }
    It 'sin ninguna directiva ni etiqueta, la ausencia es real' {
        $d = New-Dlm -Estado @()
        (Get-Veredicto @{ DLM = $d } 'PAV-DLM-01').Status | Should -Be 'NotImplemented'
        (Get-Veredicto @{ DLM = $d } 'PAV-DLM-03').Status | Should -Be 'NotImplemented'
    }
    It 'no da por descubierto Teams si su cmdlet no estaba disponible' {
        $loc = @('Exchange', 'SharePoint', 'OneDrive', 'Grupos M365' | ForEach-Object { [pscustomobject]@{ PolicyName = 'P'; Workload = $_; Coverage = 'Todos'; IncludedDetails = '' } })
        $pol = @([pscustomobject]@{ Name = 'P'; Enabled = $true; Mode = ''; Applications = ''; Workload = ''; IsAdaptivePolicy = $false; RestrictiveRetention = $false; LastModifiedUtc = '' })
        $falta = New-Traza 'Get-AppRetentionCompliancePolicy' 'Missing'
        (Get-Veredicto @{ DLM = (New-Dlm -Estado @() -Pol $pol -Loc $loc -Reg @($falta)) } 'PAV-DLM-02').Status | Should -Be 'RequiresValidation'
        (Get-Veredicto @{ DLM = (New-Dlm -Estado @() -Pol $pol -Loc $loc -Reg @($falta)) } 'PAV-AI-03').Status  | Should -Be 'RequiresValidation'
        (Get-Veredicto @{ DLM = (New-Dlm -Estado @() -Pol $pol -Loc $loc) } 'PAV-DLM-02').Status | Should -Be 'PartiallyImplemented'
    }
}

Describe 'Propiedades y estados no concluyentes' {
    BeforeAll { InModuleScope PurviewAssessment { Mock Write-PavLog { } } }

    It 'PAV-EDS-03: ubicaciones "No" -> <Esperado> (Exchange=<Ex>)' -ForEach @(
        @{ Ex = 'No';    Sp = 'No';    Od = 'No';    Esperado = 'RequiresValidation' }
        @{ Ex = 'Todos'; Sp = 'No';    Od = 'No';    Esperado = 'RequiresValidation' }
        @{ Ex = 'Todos'; Sp = 'Todos'; Od = 'Todos'; Esperado = 'Implemented' }
    ) {
        $d = [pscustomobject]@{ Cases = @([pscustomobject]@{ Name = 'c'; Status = 'Active'; MemberCount = 1 }); Searches = @()
            HoldPolicies = @([pscustomobject]@{ Name = 'h'; Enabled = $true; Exchange = $Ex; SharePoint = $Sp; OneDrive = $Od }) }
        (Get-Veredicto @{ EDS = $d } 'PAV-EDS-03').Status | Should -Be $Esperado
    }

    It 'PAV-IRM-02: salud <Salud> -> <Esperado>' -ForEach @(
        @{ Salud = @('Unknown');              Esperado = 'RequiresValidation' }
        @{ Salud = @('Healthy', '');          Esperado = 'RequiresValidation' }
        @{ Salud = @('Unhealthy', 'Unknown'); Esperado = 'PartiallyImplemented' }
        @{ Salud = @('Healthy', 'Healthy');   Esperado = 'Implemented' }
    ) {
        $d = [pscustomobject]@{ Indicators = @(); ExtensibleIndicators = @()
            Policies = @([pscustomobject]@{ Name = 'I'; Enabled = $true; Scenario = 'LeakOfInformation'; PolicyCategory = ''; InScopeTimeSpanDays = 30; HistoricTimeSpanDays = 90 })
            Health = @($Salud | ForEach-Object { [pscustomobject]@{ PolicyName = 'I'; HealthStatus = $_; ValidationIssues = '' } }) }
        (Get-Veredicto @{ IRM = $d } 'PAV-IRM-02').Status | Should -Be $Esperado
    }

    It 'PAV-AI-06: <Tipos> / <Ops> habilitada=<Hab> -> <Esperado>' -ForEach @(
        @{ Tipos = 'ExchangeItem';              Ops = 'MailItemsAccessed, Send'; Hab = $true;  Todo = $false; Esperado = 'PartiallyImplemented' }
        @{ Tipos = 'CopilotInteraction';        Ops = '';                        Hab = $true;  Todo = $false; Esperado = 'Implemented' }
        @{ Tipos = 'ConnectedAIAppInteraction'; Ops = '';                        Hab = $true;  Todo = $false; Esperado = 'Implemented' }
        @{ Tipos = 'AIAppInteraction';          Ops = '';                        Hab = $true;  Todo = $false; Esperado = 'Implemented' }
        @{ Tipos = 'CopilotInteraction';        Ops = '';                        Hab = $false; Todo = $false; Esperado = 'PartiallyImplemented' }
        @{ Tipos = '';                          Ops = '';                        Hab = $true;  Todo = $true;  Esperado = 'RequiresValidation' }
    ) {
        $d = [pscustomobject]@{ Status = [pscustomobject]@{ UnifiedAuditLogIngestion = 'Habilitada'; IngestionNote = ''; MailboxAuditing = 'Habilitada' }
            RetentionPolicies = @([pscustomobject]@{ Name = 'Mail de Copilot'; RecordTypes = $Tipos; Operations = $Ops; Enabled = $Hab; AppliesToAll = $Todo
                RetentionDuration = '12 meses'; RetentionDays = 365; DistributionStatus = 'Success' }) }
        (Get-Veredicto @{ AUDIT = $d } 'PAV-AI-06').Status | Should -Be $Esperado
    }
}

Describe 'Clasificación de tipos de información sensible' {
    It "'<Texto>' -> <Esperado>" -ForEach @(
        @{ Texto = 'Project Life Cycle docs';                      Esperado = '' }
        @{ Texto = 'Daniel - Codigo fuente';                       Esperado = '' }
        @{ Texto = 'Blockchain Address';                           Esperado = '' }
        @{ Texto = 'Merger spci draft';                            Esperado = '' }
        @{ Texto = 'AnyOfRecipientAddressContainsWords';           Esperado = '' }
        @{ Texto = 'T-PII-RFCFisico';                              Esperado = 'PII' }
        @{ Texto = 'T-RH-NSS';                                     Esperado = 'PII' }
        @{ Texto = 'DriversLicenseUS';                             Esperado = 'PII' }
        @{ Texto = "U.S. Driver's License Number";                 Esperado = 'PII' }
        @{ Texto = 'Cédula Profesional';                           Esperado = 'PII' }
        @{ Texto = 'Mexico Unique Population Registry Code (CURP)'; Esperado = 'PII' }
        @{ Texto = 'T-FIN-PCard';                                  Esperado = 'Financiero' }
        @{ Texto = 'International Banking Account Number (IBAN)';  Esperado = 'Financiero' }
        @{ Texto = 'All Medical Terms And Conditions';             Esperado = 'Salud' }
        @{ Texto = 'Healthcare';                                   Esperado = 'Salud' }
    ) {
        InModuleScope PurviewAssessment -Parameters @{ T = $Texto; E = $Esperado } {
            param($T, $E)
            @(Get-PavDlpSitCategory $T) -join ',' | Should -Be $E
        }
    }
    It 'los términos propios admiten palabra completa y comodín final' {
        InModuleScope PurviewAssessment {
            Get-PavDlpSitCategory 'Padron de Titulares'      @{ PII = @('titular') }      | Should -Be 'PII'
            Get-PavDlpSitCategory 'Base Derechohabiencia'    @{ PII = @('derechohab*') }  | Should -Be 'PII'
            @(Get-PavDlpSitCategory 'Subtitulares'           @{ PII = @('titular') }).Count | Should -Be 0
        }
    }
}

Describe 'DLP: reglas y directivas' {
    BeforeAll {
        InModuleScope PurviewAssessment { Mock Write-PavLog { } }
        function script:New-Dlp {
            param([string]$Sit, [string]$Regla = 'R1', $Reg = @(), $Inv = @())
            [pscustomobject]@{ Collection = $Reg; Inventory = $Inv
                Policies = @([pscustomobject]@{ Name = 'P'; Enabled = $true; Mode = 'Enable'; WhenChanged = (Get-Date).AddDays(-5); Workload = ''; Comment = '' })
                Rules = @([pscustomobject]@{ PolicyName = 'P'; RuleName = $Regla; Disabled = 'No'; SensitiveInfoTypes = $Sit; ConditionsTree = ''; AppRestrictions = '' }) }
        }
        $script:G = 'b7d05856-6d0a-4488-b4a8-1b5c48bab75a'
        $script:Sit = [pscustomobject]@{ Entities = @([pscustomobject]@{ Name = 'MX-CURP'; Id = $G }) }
    }
    It 'el nombre de la regla es una pista, no una prueba' {
        (Get-Veredicto @{ DLP = (New-Dlp 'Tipo interno 7' 'Datos personales') } 'PAV-DLP-02').Status | Should -Be 'RequiresValidation'
    }
    It 'reconoce un SIT propio citado solo por GUID' {
        (Get-Veredicto @{ DLP = (New-Dlp "$G | Mincount:1"); SIT = $Sit } 'PAV-DLP-02').Status | Should -Be 'Implemented'
        (Get-Veredicto @{ DLP = (New-Dlp "$G | Mincount:1"); SIT = $Sit } 'PAV-DLP-01').Status | Should -Be 'Implemented'
    }
    It 'PAV-MIP-09 también cruza por GUID' {
        $d = [pscustomobject]@{ Labels = @(); Policies = @(); AutoLabelPolicies = @(); AutoLabelRules = @([pscustomobject]@{ SensitiveInfoTypes = "$G | Mincount:1" }) }
        (Get-Veredicto @{ MIP = $d; SIT = $Sit } 'PAV-MIP-09').Status | Should -Be 'Implemented'
    }
    It 'con reglas sin leer no niega la cobertura' {
        $p = New-Traza 'Get-DlpComplianceRule' 'Partial' 'reglas no recuperadas en 1 de 2 directiva(s)'
        (Get-Veredicto @{ DLP = (New-Dlp 'Credit Card Number' -Reg @($p)) } 'PAV-DLP-02').Status | Should -Be 'RequiresValidation'
        (Get-Veredicto @{ DLP = (New-Dlp 'Credit Card Number') } 'PAV-DLP-02').Status            | Should -Be 'NotImplemented'
    }
    It 'el colector conserva las deshabilitadas en Inventory y PAV-DLP-10 las señala' {
        InModuleScope PurviewAssessment {
            Mock Assert-PavConnection { }
            function Get-DlpCompliancePolicy { [CmdletBinding()] param()
                [pscustomobject]@{ Name = 'Activa'; Enabled = $true;  Mode = 'Enable'; WhenChanged = (Get-Date).AddDays(-3) }
                [pscustomobject]@{ Name = 'Vieja';  Enabled = $false; Mode = 'Enable'; WhenChanged = (Get-Date).AddDays(-900) } }
            function Get-DlpComplianceRule { [CmdletBinding()] param($Policy) }
            $d = Get-PurviewDlpData
            $d.Policies.Name  | Should -Be 'Activa'           # el informe no cambia
            $d.Inventory.Name | Should -Be @('Activa', 'Vieja')
            $r = (Invoke-PurviewControlEvaluation -Data @{ DLP = $d }).Results | Where-Object Id -eq 'PAV-DLP-10'
            $r.Status   | Should -Be 'NotImplemented'
            $r.Evidence | Should -Match 'Vieja'
        }
    }
    It 'cumplimiento de comunicaciones: distingue deshabilitadas de inexistentes' {
        $d = [pscustomobject]@{ Policies = @(); Rules = @(); Inventory = @([pscustomobject]@{ Name = 'CC vieja'; Enabled = $false }) }
        (Get-Veredicto @{ CC = $d } 'PAV-CC-01').Evidence | Should -Match 'deshabilitadas.*CC vieja'
    }
    It 'cumplimiento de comunicaciones: sin las reglas no niega canales supervisados' {
        $d = [pscustomobject]@{ Rules = @(); Collection = @(New-Traza 'Get-SupervisoryReviewRule' 'Failed' 'x')
            Policies = @([pscustomobject]@{ Name = 'C'; Enabled = $true; Workloads = ''; PolicyStatus = 'Active'; RulesCount = 0; Reviewers = 'a' }) }
        foreach ($id in 'PAV-CC-02', 'PAV-CC-03', 'PAV-AI-04') { (Get-Veredicto @{ CC = $d } $id).Status | Should -Be 'RequiresValidation' -Because $id }
    }
}

Describe 'Puntaje y respuestas de entrevista' {
    BeforeAll { InModuleScope PurviewAssessment { Mock Write-PavLog { } } }

    It 'sin controles evaluables informa "No evaluable" y no 0%' {
        $out = Join-Path ([IO.Path]::GetTempPath()) "PavEv_$(Get-Random)"
        try {
            $ev = Invoke-PurviewControlEvaluation -Data @{ IRM = $null } -CollectionErrors @{ IRM = 'Acceso denegado' }
            $ev.OverallScore | Should -BeNullOrEmpty
            $ev.DomainScores.ScoreText | Sort-Object -Unique | Should -Be 'No evaluable'
            ($ev.Results | Where-Object Id -eq 'PAV-IRM-01').Evidence | Should -Match 'Acceso denegado'
            $h = Get-Content (Export-PurviewControlReport -Evaluation $ev -OutputPath $out -SkipExcel).HtmlPath -Raw
            $h | Should -Match 'No evaluable'
            $h | Should -Not -Match '>%<|>0%<'
        }
        finally { Remove-Item $out -Recurse -Force -ErrorAction SilentlyContinue }
    }
    It 'un dominio evaluado sin nada implementado sí puntúa 0%' {
        $ev = Invoke-PurviewControlEvaluation -Data @{ RM = (New-DatosVacios 'RM' 'Ok') } -Domain RM
        $ev.DomainScores[0].Score     | Should -Be 0
        $ev.DomainScores[0].ScoreText | Should -Be '0%'
    }
    It 'rechaza estados e identificadores no válidos' {
        { Invoke-PurviewControlEvaluation -Data @{ DLP = $null } -InterviewResponses @{ 'PAV-DLP-11' = @{ Status = 'Implementado' } } } |
            Should -Throw '*PAV-DLP-11*Implementado*'
        { Invoke-PurviewControlEvaluation -Data @{ DLP = $null } -InterviewResponses @{ 'PAV-DLP-99' = @{ Status = 'Implemented' } } } |
            Should -Throw '*PAV-DLP-99*catálogo*'
    }
    It 'admite respuestas leídas de un JSON y sin evidencia' {
        $resp = @{ 'PAV-DLP-11' = ('{"Status":"Implemented"}' | ConvertFrom-Json) }
        ((Invoke-PurviewControlEvaluation -Data @{ DLP = $null } -InterviewResponses $resp).Results | Where-Object Id -eq 'PAV-DLP-11').Status |
            Should -Be 'Implemented'
    }
}

Describe 'Orquestador: carga que falla' {
    It 'permanece en la evaluación como Requiere validación, con el motivo' {
        InModuleScope PurviewAssessment {
            Mock Write-PavLog { }; Mock Assert-PavConnection { }
            Mock Get-PurviewIrmData { throw 'sin rol IRM' }
            Mock Get-PurviewEdsData { [pscustomobject]@{ PSTypeName = 'PurviewAssessment.EdsData'; Cases = @(); HoldPolicies = @(); Searches = @() } }
            $out = Join-Path ([IO.Path]::GetTempPath()) "PavOrq_$(Get-Random)"
            try {
                $r = Invoke-PurviewAssessment -Workload EDS, IRM -OutputPath $out -SkipExcel -SkipJsonBackup -Evaluate
                $r.Evaluation.DomainScores.Domain | Should -Contain 'IRM'
                $irm = @($r.Evaluation.Results | Where-Object Domain -eq 'IRM')
                $irm.Count | Should -BeGreaterThan 0
                @($irm.Status | Sort-Object -Unique) | Should -Be 'RequiresValidation'
                ($irm | Where-Object Id -eq 'PAV-IRM-01').Evidence | Should -Match 'sin rol IRM'
            }
            finally { Remove-Item $out -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
    It 'rechaza una entrevista no válida antes de recolectar' {
        InModuleScope PurviewAssessment {
            Mock Write-PavLog { }; Mock Assert-PavConnection { }; Mock Get-PurviewIrmData { }
            { Invoke-PurviewAssessment -Workload IRM -OutputPath ([IO.Path]::GetTempPath()) -Evaluate -InterviewResponses @{ 'PAV-DLP-11' = @{ Status = 'Si' } } } |
                Should -Throw '*no válidas*'
            Should -Invoke Get-PurviewIrmData -Times 0 -Exactly
        }
    }
}
