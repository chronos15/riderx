# RiderX — Correção Etapa 10.42 RC1.1

## Motivo

A primeira versão do gerador de lockfiles executava a tarefa `wrapper` duas vezes de forma incondicional. Em Windows, a primeira execução atualizou corretamente o Wrapper do Cliente, mas o `gradlew.bat` recém-gerado não encontrou o Java na segunda execução. Isso interrompeu o processo antes de atualizar o Wrapper do Motorista, o `package-lock.json` e o manifesto dos lockfiles.

A falha não ocorreu no código Flutter: o Gradle terminou a primeira execução com `BUILD SUCCESSFUL`.

## O que esta correção altera

Somente arquivos de automação, validação, CI e documentação. Nenhuma tela, controller, serviço de corrida, navegação, pagamento, migration ou Edge Function foi alterada.

- Detecta automaticamente um JDK 21 válido em `JAVA_HOME`, PATH, Android Studio/JBR, instalações comuns de JDK e saída do `flutter doctor -v`.
- Configura `JAVA_HOME` e PATH apenas no processo atual.
- Rejeita variáveis de ambiente com quebras de linha.
- Normaliza `gradlew.bat` para CRLF sem BOM antes de executá-lo.
- Não executa mais o Wrapper duas vezes sem necessidade.
- A segunda execução ocorre somente quando JAR, URL ou checksum ainda não correspondem ao Gradle 8.13.
- Atualiza Cliente e Motorista de forma independente e restaura o Wrapper anterior caso uma atualização falhe.
- Preserva ou restaura os lockfiles anteriores caso Flutter, npm, manifesto ou Release Gate falhem.
- Atualiza o `package-lock.json` com `--package-lock-only` e valida a versão do Admin.
- Registra a última execução em `artifacts/release_candidate/LOCKFILE_GENERATION_LAST_RUN.json`.
- Os scripts de verificação e build também resolvem Java 21 automaticamente.

## Aplicação sobre seu projeto atual

Extraia o ZIP da correção na raiz do projeto e permita substituir somente os arquivos existentes. O pacote incremental não contém apps, wrappers, lockfiles ou `.env`, portanto não sobrescreve o estado parcial já gerado na sua máquina.

Na raiz do projeto, execute novamente:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\generate_lockfiles_10_42.ps1
```

O script deve reconhecer que o Wrapper do Cliente já está correto, atualizar apenas o Motorista, regenerar o `package-lock.json` para `1.0.4`, criar o manifesto e executar o gate estrito.

Depois execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\verify_release_candidate_10_42.ps1 `
  -StrictLockfiles
```

O resultado exigido é zero falhas.

## Caso Java 21 realmente não esteja instalado

A nova mensagem informará as instalações encontradas. Configure um JDK 21 válido, por exemplo apenas para a janela atual:

```powershell
$env:JAVA_HOME = 'C:\Program Files\Android\Android Studio\jbr'
$env:Path = "$env:JAVA_HOME\bin;$env:Path"
& "$env:JAVA_HOME\bin\java.exe" -version
```

O caminho acima é somente um exemplo; use o diretório real exibido na sua máquina.

## Arquivos modificados

- `scripts/release_toolchain_10_42.ps1`
- `scripts/generate_lockfiles_10_42.ps1`
- `scripts/generate_lockfiles_10_42.sh`
- `scripts/verify_release_candidate_10_42.ps1`
- `scripts/build_release_candidate_10_42.ps1`
- `scripts/build_release_candidate_10_42.sh`
- `scripts/verify_release_candidate_10_42.py`
- `scripts/write_lockfile_manifest_10_42.py`
- `riderx-toolchain.lock.json`
- `.github/workflows/riderx-release-candidate.yml`

## Estado esperado após a correção

- Wrapper Cliente: SHA-256 oficial do Gradle 8.13.
- Wrapper Motorista: SHA-256 oficial do Gradle 8.13.
- `apps/client_app/pubspec.lock`: presente.
- `apps/driver_app/pubspec.lock`: presente.
- `apps/admin_panel/package-lock.json`: versão raiz `1.0.4`.
- `artifacts/release_candidate/LOCKFILES_MANIFEST.json`: presente e coerente.
