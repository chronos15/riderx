# Rider X — Etapa 10.41

## Security Hardening compatível e Release Guard

Esta etapa corrige as permissões críticas identificadas na análise sem remover os fluxos atuais de cliente, motorista, navegação, pagamentos, agendamentos, histórico ou painel administrativo.

## Correções aplicadas

### Contas e perfis

- O `role` enviado pelo próprio signup aceita somente `client` ou `driver`.
- Uma conta não pode se promover para `admin` alterando a tabela `profiles`.
- Um administrador novo deve ser promovido por contexto administrativo seguro:
  - `app_metadata.platform_role = admin` via service role; ou
  - `admin_set_user_role_rpc` por um administrador já ativo.
- Nome, telefone e avatar continuam editáveis normalmente.
- CPF/CNPJ continua sendo cadastrado pela RPC existente.

### Motoristas

- Inserção direta sempre nasce com:
  - `approval_status = pending`;
  - `is_online = false`;
  - nota e total de corridas zerados;
  - sem localização operacional forjada.
- O motorista não consegue alterar diretamente aprovação, nota, viagens, online/offline ou GPS.
- As RPCs existentes de GPS, online/offline, início/fim de corrida e matching continuam autorizadas.
- Alterar documento pessoal ou data de nascimento reabre a análise e deixa o motorista offline.

### Veículos e documentos

- Motorista pode cadastrar, editar, trocar foto, marcar veículo principal e reenviar documentos.
- Alterações que afetam a validação mudam o item automaticamente para `pending`.
- Motorista não consegue aprovar ou reprovar o próprio veículo/documento.
- Aceite de termos somente pela RPC oficial.
- Aprovação pelo Admin passou a usar RPC auditada:
  - `admin_review_vehicle_rpc`;
  - `admin_review_document_rpc`.

### Modo de motorista teste

A função de autoaprovação foi preservada, mas agora só funciona quando:

```text
platform_operation_settings.allow_test_mode = true
```

Com o valor `false`:

- a RPC recusa a autoaprovação;
- o botão “Ativar motorista teste” não aparece no app Driver.

Em produção, mantenha esse campo desligado.

## Compatibilidade preservada

| Fluxo | Situação após 10.41 |
|---|---|
| Cadastro Cliente | Mantido |
| Cadastro Motorista | Mantido pela `ensure_driver_profile_rpc` |
| Editar perfil | Mantido |
| Enviar documentos | Mantido |
| Cadastrar/editar veículo | Mantido |
| Escolher veículo principal | Mantido |
| Aprovação no Admin | Mantida e auditada |
| Ficar online/offline | Mantido por RPC |
| Atualização de GPS | Mantida por RPC |
| Matching e chamadas | Não alterado |
| Corridas agendadas | Não alterado |
| Pagamentos e Stripe | Não alterados |
| Navegação Mapbox | Não alterada |
| Histórico do cliente | Não alterado |

## Ordem obrigatória de publicação

1. Criar backup do banco Supabase.
2. Executar a validação local:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_hotfix_10_41_security.ps1 `
  -Action validate
```

3. Publicar a migration 039:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_hotfix_10_41_security.ps1 `
  -Action db-push
```

4. Executar no SQL Editor:

```text
supabase/snippets/039_security_hardening_post_deploy_checks.sql
```

5. Confirmar `allow_test_mode = false` em produção.
6. Publicar o painel Admin.
7. Publicar o Driver App `1.0.41+57`.
8. Executar o checklist de regressão abaixo.

Não publique o novo Driver App antes da migration. A versão foi preparada para mostrar uma mensagem clara quando a RPC ainda não estiver disponível, mas a ordem banco → aplicativos evita qualquer janela de incompatibilidade.

## Checklist mínimo de regressão

### Cliente

- Criar conta e editar nome/telefone.
- Solicitar corrida e cancelar.
- Fechar e abrir o app durante busca.
- Alterar origem/destino durante busca.
- Consultar e cancelar agendamento.
- Executar pagamento online de teste.

### Motorista

- Criar conta e completar dados.
- Cadastrar e editar veículo.
- Trocar veículo principal.
- Enviar e reenviar documento.
- Submeter cadastro para análise.
- Aprovar pelo Admin e ficar online.
- Atualizar localização e receber chamada.
- Aceitar, iniciar e finalizar corrida.
- Confirmar que edição de documento pessoal reabre a análise.

### Administração

- Aprovar/reprovar documento.
- Aprovar/reprovar veículo.
- Aprovar/reprovar motorista.
- Bloquear e desbloquear cliente.
- Confirmar registros em `admin_logs`.
- Confirmar que modo teste desligado bloqueia autoaprovação.

### Testes negativos obrigatórios

Com uma conta Cliente comum, confirmar que falham:

```sql
update profiles set role = 'admin' where id = auth.uid();
update profiles set status = 'active' where id = auth.uid();
```

Com uma conta Motorista comum, confirmar que falham ou são neutralizados:

```sql
update drivers set approval_status = 'approved';
update drivers set rating = 5, total_trips = 999;
update vehicles set status = 'approved';
update driver_documents set status = 'approved';
```

## Validações executadas nesta entrega

- Verificador 10.41: **43/43**.
- Verificador de regressão 10.40.38: **15/15**.
- Integridade: **592 arquivos preservados** sem alteração.
- Escopo de produto alterado: somente Driver, serviços de aprovação do Admin e migration 039.

Não foi possível executar `flutter analyze`, builds Android ou o build completo do Admin neste ambiente. O Flutter não está instalado e o registry disponível retornou 404 para `@supabase/supabase-js@2.57.4`. Esses testes devem ser executados no ambiente oficial antes da publicação pública.

## Recuperação

Não remova os triggers isoladamente em produção. Em caso de falha na publicação da migration:

1. não publique os apps;
2. registre o erro do `db push`;
3. corrija a migration em ambiente de homologação;
4. restaure o backup apenas se a migration tiver sido aplicada parcialmente e não puder ser corrigida por uma migration complementar.
