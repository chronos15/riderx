# Projeto completo — RiderX Etapa 10.44

Este pacote contém a árvore completa do projeto baseada na entrega limpa da Etapa 10.43, acrescida da estabilização conservadora 10.44.

## Importante sobre o RC1.1

Os wrappers Gradle e lockfiles válidos foram gerados no computador de desenvolvimento após a correção RC1.1 e não estavam presentes no pacote completo recebido para esta etapa. Por isso, ao usar este ZIP como nova pasta, execute novamente:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\generate_lockfiles_10_42.ps1
```

Quem já possui o projeto local aprovado pela RC1.1 deve preferir o pacote simplificado 10.44, que preserva wrappers, lockfiles, `.env` e assinatura existentes.

Nenhum segredo, `.env`, keystore ou `key.properties` é incluído neste pacote.
