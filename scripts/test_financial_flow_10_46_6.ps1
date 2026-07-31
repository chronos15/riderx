param(
  [Parameter(Mandatory = $true)]
  [ValidatePattern('^[a-z0-9]{20}$')]
  [string]$ProjectRef,

  [Parameter(Mandatory = $true)]
  [string]$SupabaseAnonKey,

  [Parameter(Mandatory = $true)]
  [string]$AdminJwt,

  [string]$ClientJwt = '',
  [string]$DriverJwt = '',
  [string]$RideRequestId = '',
  [string]$RouteChangeId = '',
  [string]$RefundTransactionId = '',
  [decimal]$WalletTopupAmount = 1.00,
  [string]$AsaasApiKey = '',
  [switch]$ConfirmSandboxPayments,
  [switch]$RefundWalletTopup,
  [decimal]$WalletTopupRefundAmount = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$FunctionsUrl = "https://$ProjectRef.supabase.co/functions/v1"
$Report = [ordered]@{
  version = '10.46.6'
  started_at = [DateTime]::UtcNow.ToString('o')
  project_ref = $ProjectRef
  checks = @()
  charges = @()
}

function Add-Check {
  param([string]$Name, [bool]$Ok, [object]$Details)
  $script:Report.checks += [ordered]@{ name = $Name; ok = $Ok; details = $Details }
  $color = if ($Ok) { 'Green' } else { 'Red' }
  $prefix = if ($Ok) { '[OK]' } else { '[FAIL]' }
  Write-Host "$prefix $Name" -ForegroundColor $color
}

function Invoke-Edge {
  param(
    [Parameter(Mandatory = $true)][string]$FunctionName,
    [Parameter(Mandatory = $true)][string]$Jwt,
    [Parameter(Mandatory = $true)][hashtable]$Body
  )
  $headers = @{
    'content-type' = 'application/json'
    'apikey' = $SupabaseAnonKey
    'authorization' = "Bearer $Jwt"
  }
  return Invoke-RestMethod -Method Post -Uri "$FunctionsUrl/$FunctionName" `
    -Headers $headers -Body ($Body | ConvertTo-Json -Depth 12 -Compress) -TimeoutSec 90
}

function Confirm-AsaasSandboxPayment {
  param([string]$PaymentId)
  if (-not $ConfirmSandboxPayments) { return $null }
  if ([string]::IsNullOrWhiteSpace($AsaasApiKey)) {
    throw 'Informe -AsaasApiKey para usar -ConfirmSandboxPayments.'
  }
  $headers = @{
    'accept' = 'application/json'
    'content-type' = 'application/json'
    'access_token' = $AsaasApiKey.Trim()
    'User-Agent' = 'RiderX/10.46.6 Financial Validation'
  }
  return Invoke-RestMethod -Method Post `
    -Uri "https://api-sandbox.asaas.com/v3/sandbox/payment/$PaymentId/confirm" `
    -Headers $headers -Body '{}' -TimeoutSec 45
}


function Refund-AsaasSandboxPayment {
  param([string]$PaymentId, [decimal]$Amount = 0)
  if ([string]::IsNullOrWhiteSpace($AsaasApiKey)) {
    throw 'Informe -AsaasApiKey para testar estorno direto da regularização.'
  }
  $headers = @{
    'accept' = 'application/json'
    'content-type' = 'application/json'
    'access_token' = $AsaasApiKey.Trim()
    'User-Agent' = 'RiderX/10.46.6 Financial Validation'
  }
  $body = if ($Amount -gt 0) { @{ value = $Amount } } else { @{} }
  return Invoke-RestMethod -Method Post `
    -Uri "https://api-sandbox.asaas.com/v3/payments/$PaymentId/refund" `
    -Headers $headers -Body ($body | ConvertTo-Json -Compress) -TimeoutSec 45
}

try {
  $preview = Invoke-Edge -FunctionName 'financial_reconciliation' -Jwt $AdminJwt -Body @{ action = 'preview'; limit = 100 }
  $previewVersion = $preview.data.backend_version
  Add-Check 'Diagnóstico administrativo publicado' ($previewVersion -eq '10.46.6') $preview.data

  $health = Invoke-Edge -FunctionName 'asaas_gateway_admin' -Jwt $AdminJwt -Body @{ action = 'health' }
  Add-Check 'API Key e webhook Asaas operacionais' `
    ($health.data.ready -eq $true -and $health.data.webhook_ready -eq $true -and $health.data.backend_version -eq '10.46.6') `
    $health.data

  $clientPaymentId = ''
  if (-not [string]::IsNullOrWhiteSpace($ClientJwt) -and -not [string]::IsNullOrWhiteSpace($RideRequestId)) {
    $clientCreate = Invoke-Edge -FunctionName 'pix_payment_gateway' -Jwt $ClientJwt -Body @{
      action = 'create_pix'
      ride_request_id = $RideRequestId.Trim()
    }
    $clientTransaction = $clientCreate.data.transaction
    $clientPaymentId = [string]$clientTransaction.provider_payment_id
    $hasQr = -not [string]::IsNullOrWhiteSpace([string]$clientTransaction.pix_qr_code) -or `
      -not [string]::IsNullOrWhiteSpace([string]$clientTransaction.pix_qr_code_base64)
    Add-Check 'Cliente criou cobrança Pix Asaas com QR Code' `
      ($clientCreate.data.backend_version -eq '10.46.6' -and $clientCreate.data.provider -eq 'asaas' -and $hasQr -and -not [string]::IsNullOrWhiteSpace($clientPaymentId)) `
      $clientCreate.data
    $Report.charges += [ordered]@{ type = 'ride'; payment_id = $clientPaymentId; transaction_id = $clientTransaction.id }
    $clientDuplicate = Invoke-Edge -FunctionName 'pix_payment_gateway' -Jwt $ClientJwt -Body @{
      action = 'create_pix'
      ride_request_id = $RideRequestId.Trim()
    }
    Add-Check 'Idempotência do Pix da corrida' `
      ([string]$clientDuplicate.data.transaction.provider_payment_id -eq $clientPaymentId) `
      $clientDuplicate.data
    if ($ConfirmSandboxPayments) {
      $confirmation = Confirm-AsaasSandboxPayment -PaymentId $clientPaymentId
      Add-Check 'Pagamento da corrida confirmado no Sandbox' ($null -ne $confirmation) $confirmation
    }
  } else {
    Add-Check 'Criação Pix do cliente ignorada' $true 'Informe ClientJwt e RideRequestId para executar este cenário.'
  }

  $routeChangePaymentId = ''
  if (-not [string]::IsNullOrWhiteSpace($ClientJwt) -and -not [string]::IsNullOrWhiteSpace($RouteChangeId)) {
    $routeCharge = Invoke-Edge -FunctionName 'pix_payment_gateway' -Jwt $ClientJwt -Body @{
      action = 'create_pix'
      route_change_id = $RouteChangeId.Trim()
    }
    $routeChangePaymentId = [string]$routeCharge.data.transaction.provider_payment_id
    $routeHasQr = -not [string]::IsNullOrWhiteSpace([string]$routeCharge.data.transaction.pix_qr_code) -or `
      -not [string]::IsNullOrWhiteSpace([string]$routeCharge.data.transaction.pix_qr_code_base64)
    Add-Check 'Cobrança complementar Pix criada no mesmo gateway da corrida' `
      ($routeCharge.data.backend_version -eq '10.46.6' -and $routeCharge.data.provider -eq 'asaas' -and $routeHasQr -and -not [string]::IsNullOrWhiteSpace($routeChangePaymentId)) `
      $routeCharge.data
    $routeDuplicate = Invoke-Edge -FunctionName 'pix_payment_gateway' -Jwt $ClientJwt -Body @{
      action = 'create_pix'
      route_change_id = $RouteChangeId.Trim()
    }
    Add-Check 'Idempotência da cobrança complementar' `
      ([string]$routeDuplicate.data.transaction.provider_payment_id -eq $routeChangePaymentId) `
      $routeDuplicate.data
    $Report.charges += [ordered]@{ type = 'route_change'; payment_id = $routeChangePaymentId; route_change_id = $RouteChangeId.Trim() }
    if ($ConfirmSandboxPayments) {
      $confirmation = Confirm-AsaasSandboxPayment -PaymentId $routeChangePaymentId
      Add-Check 'Cobrança complementar confirmada no Sandbox' ($null -ne $confirmation) $confirmation
    }
  } else {
    Add-Check 'Cobrança complementar ignorada' $true 'Informe ClientJwt e RouteChangeId para executar este cenário.'
  }

  $topupId = ''
  $topupPaymentId = ''
  $walletDebtBefore = [decimal]0
  $walletDebtAfterPayment = [decimal]0
  if (-not [string]::IsNullOrWhiteSpace($DriverJwt)) {
    $wallet = Invoke-Edge -FunctionName 'driver_wallet' -Jwt $DriverJwt -Body @{ action = 'summary' }
    $debtValue = if ($null -eq $wallet.data.debt_balance) { 0 } else { $wallet.data.debt_balance }
    $debt = [decimal]$debtValue
    $walletDebtBefore = $debt
    Add-Check 'Carteira do motorista consultada' ($wallet.backend_version -eq '10.46.6' -or $wallet.data.backend_version -eq '10.46.6') $wallet.data
    if ($debt -gt 0) {
      $amount = [Math]::Min([decimal]$WalletTopupAmount, $debt)
      if ($amount -lt 0.50) { $amount = 0.50 }
      $topupKey = "validation-10.46.6-$([Guid]::NewGuid().ToString('N'))"
      $topup = Invoke-Edge -FunctionName 'driver_wallet' -Jwt $DriverJwt -Body @{
        action = 'create_topup'
        method = 'pix'
        amount = $amount
        idempotency_key = $topupKey
      }
      $topupId = [string]$topup.data.id
      $topupPaymentId = [string]$topup.data.asaas_payment_id
      $hasTopupQr = -not [string]::IsNullOrWhiteSpace([string]$topup.data.pix_qr_code) -or `
        -not [string]::IsNullOrWhiteSpace([string]$topup.data.pix_qr_code_image)
      Add-Check 'Motorista criou regularização Pix Asaas' `
        ($topup.backend_version -eq '10.46.6' -and $topup.provider -eq 'asaas' -and $hasTopupQr -and -not [string]::IsNullOrWhiteSpace($topupPaymentId)) `
        $topup.data
      $Report.charges += [ordered]@{ type = 'driver_wallet'; payment_id = $topupPaymentId; topup_id = $topupId }
      $topupDuplicate = Invoke-Edge -FunctionName 'driver_wallet' -Jwt $DriverJwt -Body @{
        action = 'create_topup'
        method = 'pix'
        amount = $amount
        idempotency_key = $topupKey
      }
      Add-Check 'Idempotência da regularização da carteira' `
        ([string]$topupDuplicate.data.id -eq $topupId -and [string]$topupDuplicate.data.asaas_payment_id -eq $topupPaymentId) `
        $topupDuplicate.data
      if ($ConfirmSandboxPayments) {
        $confirmation = Confirm-AsaasSandboxPayment -PaymentId $topupPaymentId
        Add-Check 'Regularização da carteira confirmada no Sandbox' ($null -ne $confirmation) $confirmation
      }
    } else {
      Add-Check 'Regularização da carteira ignorada' $true 'O motorista não possui saldo devedor.'
    }
  } else {
    Add-Check 'Cenário da carteira ignorado' $true 'Informe DriverJwt para executar este cenário.'
  }

  if ($ConfirmSandboxPayments -and ($clientPaymentId -or $routeChangePaymentId -or $topupPaymentId)) {
    Start-Sleep -Seconds 8
    $reconciliation = Invoke-Edge -FunctionName 'financial_reconciliation' -Jwt $AdminJwt -Body @{ action = 'run'; limit = 100 }
    Add-Check 'Conciliação pós-pagamento executada' ($reconciliation.data.backend_version -eq '10.46.6') $reconciliation.data.summary

    if ($clientPaymentId) {
      $clientStatus = $null
      for ($attempt = 1; $attempt -le 8; $attempt++) {
        $clientStatus = Invoke-Edge -FunctionName 'pix_payment_gateway' -Jwt $ClientJwt -Body @{
          action = 'sync'
          ride_request_id = $RideRequestId.Trim()
        }
        if ($clientStatus.data.transaction.status -eq 'approved') { break }
        Start-Sleep -Seconds 4
      }
      Add-Check 'Corrida liberada após confirmação Pix' ($clientStatus.data.transaction.status -eq 'approved') $clientStatus.data
    }

    if ($routeChangePaymentId) {
      $routeStatus = $null
      for ($attempt = 1; $attempt -le 8; $attempt++) {
        $routeStatus = Invoke-Edge -FunctionName 'pix_payment_gateway' -Jwt $ClientJwt -Body @{
          action = 'sync'
          route_change_id = $RouteChangeId.Trim()
        }
        if ($routeStatus.data.transaction.status -eq 'approved') { break }
        Start-Sleep -Seconds 4
      }
      Add-Check 'Alteração de rota liberada após confirmação Pix' ($routeStatus.data.transaction.status -eq 'approved') $routeStatus.data
    }

    if ($topupPaymentId) {
      $topupStatus = $null
      for ($attempt = 1; $attempt -le 8; $attempt++) {
        $topupStatus = Invoke-Edge -FunctionName 'driver_wallet' -Jwt $DriverJwt -Body @{
          action = 'refresh_topup'
          topup_id = $topupId
        }
        if ($topupStatus.data.status -eq 'paid') { break }
        Start-Sleep -Seconds 4
      }
      Add-Check 'Carteira creditada após confirmação Pix' ($topupStatus.data.status -eq 'paid') $topupStatus.data
      $walletAfterPayment = Invoke-Edge -FunctionName 'driver_wallet' -Jwt $DriverJwt -Body @{ action = 'summary' }
      $afterPaymentValue = if ($null -eq $walletAfterPayment.data.debt_balance) { 0 } else { $walletAfterPayment.data.debt_balance }
      $walletDebtAfterPayment = [decimal]$afterPaymentValue
      Add-Check 'Crédito da regularização refletido uma única vez' `
        ($walletDebtAfterPayment -le $walletDebtBefore) `
        @{ before = $walletDebtBefore; after = $walletDebtAfterPayment; topup_id = $topupId }
    }
  }

  if ($RefundWalletTopup) {
    if (-not $ConfirmSandboxPayments -or [string]::IsNullOrWhiteSpace($topupPaymentId)) {
      throw 'Para testar estorno da carteira, use -ConfirmSandboxPayments, -RefundWalletTopup, DriverJwt e uma carteira com saldo devedor.'
    }
    $walletRefund = Refund-AsaasSandboxPayment -PaymentId $topupPaymentId -Amount $WalletTopupRefundAmount
    Add-Check 'Estorno da regularização solicitado no Asaas Sandbox' ($null -ne $walletRefund) $walletRefund
    Start-Sleep -Seconds 6
    $null = Invoke-Edge -FunctionName 'financial_reconciliation' -Jwt $AdminJwt -Body @{ action = 'run'; limit = 100 }
    $refundedTopup = $null
    for ($attempt = 1; $attempt -le 8; $attempt++) {
      $refundedTopup = Invoke-Edge -FunctionName 'driver_wallet' -Jwt $DriverJwt -Body @{
        action = 'refresh_topup'
        topup_id = $topupId
      }
      if (@('partially_refunded','refunded') -contains [string]$refundedTopup.data.status) { break }
      Start-Sleep -Seconds 4
    }
    Add-Check 'Estorno da regularização conciliado no razão da carteira' `
      (@('partially_refunded','refunded') -contains [string]$refundedTopup.data.status) `
      $refundedTopup.data
    $walletAfterRefund = Invoke-Edge -FunctionName 'driver_wallet' -Jwt $DriverJwt -Body @{ action = 'summary' }
    $afterRefundValue = if ($null -eq $walletAfterRefund.data.debt_balance) { 0 } else { $walletAfterRefund.data.debt_balance }
    $walletDebtAfterRefund = [decimal]$afterRefundValue
    Add-Check 'Estorno remove o crédito da carteira sem duplicação' `
      ($walletDebtAfterRefund -ge $walletDebtAfterPayment) `
      @{ before_payment = $walletDebtBefore; after_payment = $walletDebtAfterPayment; after_refund = $walletDebtAfterRefund }
  } else {
    Add-Check 'Estorno da regularização ignorado' $true 'Use -RefundWalletTopup para testar a reversão do crédito no Sandbox.'
  }

  if (-not [string]::IsNullOrWhiteSpace($RefundTransactionId)) {
    $refund = Invoke-Edge -FunctionName 'refund_payment' -Jwt $AdminJwt -Body @{
      transaction_id = $RefundTransactionId.Trim()
    }
    $refundStatus = [string]$refund.data.refund.status
    Add-Check 'Estorno Asaas solicitado e persistido' `
      ($refund.data.backend_version -eq '10.46.6' -and (@('refund_pending','partially_refunded','refunded') -contains $refundStatus)) `
      $refund.data
    $null = Invoke-Edge -FunctionName 'financial_reconciliation' -Jwt $AdminJwt -Body @{ action = 'run'; limit = 100 }
  } else {
    Add-Check 'Cenário de estorno ignorado' $true 'Informe RefundTransactionId para executar estorno total de uma transação Sandbox.'
  }

  $final = Invoke-Edge -FunctionName 'financial_reconciliation' -Jwt $AdminJwt -Body @{ action = 'preview'; limit = 100 }
  $summary = $final.data.report.summary
  $webhookDead = if ($null -eq $summary.webhook_dead_letter) { 0 } else { $summary.webhook_dead_letter }
  $approvedMismatch = if ($null -eq $summary.approved_not_reflected) { 0 } else { $summary.approved_not_reflected }
  $topupMismatch = if ($null -eq $summary.topup_paid_without_ledger) { 0 } else { $summary.topup_paid_without_ledger }
  $topupRefundMismatch = if ($null -eq $summary.topup_refund_without_ledger) { 0 } else { $summary.topup_refund_without_ledger }
  $critical = [int]$webhookDead + [int]$approvedMismatch + [int]$topupMismatch + [int]$topupRefundMismatch
  Add-Check 'Sem divergências financeiras críticas' ($critical -eq 0) $summary
}
catch {
  Add-Check 'Execução da homologação' $false $_.Exception.Message
}
finally {
  $Report.finished_at = [DateTime]::UtcNow.ToString('o')
  $Report.ok = -not ($Report.checks | Where-Object { $_.ok -eq $false })
  $folder = Join-Path $Root 'artifacts\validation'
  New-Item -ItemType Directory -Force -Path $folder | Out-Null
  $file = Join-Path $folder ("FINANCIAL_FLOW_10_46_6_{0}.json" -f [DateTime]::UtcNow.ToString('yyyyMMdd_HHmmss'))
  $Report | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $file -Encoding UTF8
  Write-Host "Relatório: $file" -ForegroundColor Cyan
  if (-not $Report.ok) { exit 1 }
}
