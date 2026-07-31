#!/usr/bin/env python3
from __future__ import annotations
from pathlib import Path
import hashlib, json, py_compile, subprocess, sys

ROOT = Path(__file__).resolve().parents[1]
BASELINE = Path('/mnt/data/riderx_rc_10_42') if Path('/mnt/data/riderx_rc_10_42').is_dir() else None
ok: list[str] = []
fail: list[str] = []

def check(label: str, condition: bool, detail: str = '') -> None:
    (ok if condition else fail).append(label + (f' — {detail}' if detail else ''))
    print(f"[{'OK' if condition else 'FAIL'}] {label}" + (f' — {detail}' if detail else ''))

def text(rel: str) -> str:
    return (ROOT / rel).read_text(encoding='utf-8', errors='replace')

required = [
    'scripts/release_toolchain_10_42.ps1',
    'scripts/generate_lockfiles_10_42.ps1',
    'scripts/generate_lockfiles_10_42.sh',
    'scripts/verify_release_candidate_10_42.ps1',
    'scripts/build_release_candidate_10_42.ps1',
    'scripts/verify_release_candidate_10_42.py',
    'scripts/write_lockfile_manifest_10_42.py',
    'README_HOTFIX_10_42_RC1_1.md',
    'HOTFIX_10_42_RC1_1_APPLIED.txt',
]
for rel in required:
    check('arquivo obrigatório: ' + rel, (ROOT / rel).is_file())

helper = text('scripts/release_toolchain_10_42.ps1')
generator = text('scripts/generate_lockfiles_10_42.ps1')
verify_ps = text('scripts/verify_release_candidate_10_42.ps1')
build_ps = text('scripts/build_release_candidate_10_42.ps1')
verify_py = text('scripts/verify_release_candidate_10_42.py')
manifest_py = text('scripts/write_lockfile_manifest_10_42.py')
lock = json.loads(text('riderx-toolchain.lock.json'))

for token in [
    'Resolve-RiderXJavaHome', 'Initialize-RiderXJava', 'Java binary at:',
    'Android Studio\\jbr', 'Eclipse Adoptium', 'Microsoft\\jdk-21',
    'contém quebra de linha', 'Normalize-RiderXBatchFile', 'WriteAllText',
]:
    check('helper contém: ' + token, token in helper)

for token in [
    "Initialize-RiderXJava -RequiredMajor 21",
    "Test-WrapperState",
    "Restore-DirectorySnapshot",
    "Wrapper ainda incompleto; executando a segunda atualização",
    "Backup-LockfileState",
    "Restore-LockfileState",
    "--package-lock-only",
    "--no-audit",
    "LOCKFILE_GENERATION_LAST_RUN.json",
    "releaseCandidate = 'RC1.1'",
]:
    check('gerador contém: ' + token, token in generator)

first_call = generator.find('& .\\gradlew.bat @wrapperArgs')
conditional = generator.find("if (-not (Test-WrapperState -AndroidPath $android))", first_call + 1)
second_call = generator.find('& .\\gradlew.bat @wrapperArgs', first_call + 1)
check('segunda execução é condicional', first_call >= 0 and conditional > first_call and second_call > conditional)
check('gerador não executa wrapper duas vezes incondicionalmente', generator.count('& .\\gradlew.bat @wrapperArgs') == 2)
check('verify inicializa Java 21', "Initialize-RiderXJava -RequiredMajor 21" in verify_ps)
check('build inicializa Java 21', "Initialize-RiderXJava -RequiredMajor 21" in build_ps)
check('build usa saída RC1.1', 'release-output/10.42-RC1.1' in build_ps)
check('toolchain identifica RC1.1', lock.get('releaseCandidate') == 'RC1.1')
check('manifest identifica RC1.1', "'releaseCandidate':'RC1.1'" in manifest_py)
check('verificador identifica RC1.1', "'releaseCandidate':'RC1.1'" in verify_py)
check('verificador exige helper', 'scripts/release_toolchain_10_42.ps1' in verify_py)

for rel in ['scripts/check_toolchain_10_42.py','scripts/prepare_release_env_10_42.py','scripts/verify_release_candidate_10_42.py','scripts/write_lockfile_manifest_10_42.py','scripts/verify_hotfix_10_42_rc1_1.py']:
    try:
        py_compile.compile(str(ROOT / rel), doraise=True)
        check('Python compila: ' + rel, True)
    except Exception as exc:
        check('Python compila: ' + rel, False, str(exc))

for rel in ['scripts/generate_lockfiles_10_42.sh','scripts/verify_release_candidate_10_42.sh','scripts/build_release_candidate_10_42.sh']:
    p = subprocess.run(['bash','-n',str(ROOT / rel)], capture_output=True, text=True)
    check('Shell válido: ' + rel, p.returncode == 0, p.stderr.strip())

# Garantia de escopo: arquivos funcionais precisam permanecer byte a byte iguais ao RC1.
if BASELINE:
    scopes = ['apps/client_app/lib','apps/client_app/test','apps/driver_app/lib','apps/driver_app/test','apps/admin_panel/src','supabase','packages/shared']
    changed: list[str] = []
    for scope in scopes:
        base_dir = BASELINE / scope
        new_dir = ROOT / scope
        base_files = {p.relative_to(BASELINE).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest() for p in base_dir.rglob('*') if p.is_file()}
        new_files = {p.relative_to(ROOT).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest() for p in new_dir.rglob('*') if p.is_file()}
        for rel in sorted(set(base_files) | set(new_files)):
            if base_files.get(rel) != new_files.get(rel): changed.append(rel)
    check('nenhum arquivo funcional alterado', not changed, ', '.join(changed[:10]))
else:
    check('baseline local disponível para comparação funcional', False)

report = {
    'stage': '10.42',
    'releaseCandidate': 'RC1.1',
    'passed': len(ok),
    'failed': len(fail),
    'ok': ok,
    'failures': fail,
}
out = ROOT / 'artifacts/release_candidate/HOTFIX_10_42_RC1_1_VALIDATION.json'
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
print(f'\nResultado: {len(ok)} aprovadas, {len(fail)} falhas.')
raise SystemExit(1 if fail else 0)
