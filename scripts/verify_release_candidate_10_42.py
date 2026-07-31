#!/usr/bin/env python3
"""Quality gate estrutural da Etapa 10.42 sem alterar código funcional."""
from __future__ import annotations
import argparse, hashlib, json, re, subprocess, sys
from datetime import datetime, timezone
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]

ap=argparse.ArgumentParser()
ap.add_argument('--strict-lockfiles',action='store_true')
ap.add_argument('--enforce-functional-baseline',action='store_true')
ap.add_argument('--report',default='artifacts/release_candidate/VALIDATION_RESULT.json')
args=ap.parse_args()
oks=[]; warnings=[]; failures=[]
def check(label: str, condition: bool, detail: str=''):
    (oks if condition else failures).append((label,detail))
def warn(label:str,detail:str=''): warnings.append((label,detail))
def read(rel): return (ROOT/rel).read_text(encoding='utf-8',errors='ignore')

required=[
 '.fvmrc','.nvmrc','.java-version','.gitattributes','.gitignore','riderx-toolchain.lock.json',
 'scripts/check_toolchain_10_42.py','scripts/prepare_release_env_10_42.py',
 'scripts/generate_lockfiles_10_42.ps1','scripts/generate_lockfiles_10_42.sh','scripts/release_toolchain_10_42.ps1',
 'scripts/verify_release_candidate_10_42.py','scripts/verify_release_candidate_10_42.ps1',
 'scripts/verify_release_candidate_10_42.sh','scripts/build_release_candidate_10_42.ps1',
 'scripts/build_release_candidate_10_42.sh',
 '.github/workflows/riderx-quality-gate.yml','.github/workflows/riderx-release-candidate.yml',
 'artifacts/release_candidate/STAGE_10_42_FUNCTIONAL_BASELINE.sha256',
]
for rel in required: check('arquivo obrigatório: '+rel,(ROOT/rel).is_file())

try: tool=json.loads(read('riderx-toolchain.lock.json'))
except Exception as e: tool={}; failures.append(('toolchain JSON válido',str(e)))
expected={'flutter':'3.38.6','dart':'3.10.7','node':'22.16.0','npm':'10.9.2','java':'21','gradle':'8.13','androidGradlePlugin':'8.13.2','kotlin':'2.3.10','androidNdk':'28.2.13676358','gradleDistributionSha256':'20f1b1176237254a6fc204d8434196fa11a4cfb387567519c61556e8710aed78','gradleWrapperJarSha256':'81a82aaea5abcc8ff68b3dfcb58b3c3c429378efd98e7433460610fecd7ae45f'}
for k,v in expected.items(): check(f'toolchain fixa {k}={v}',str(tool.get(k))==v,str(tool.get(k)))
check('.fvmrc fixa Flutter 3.38.6',json.loads(read('.fvmrc')).get('flutter')=='3.38.6')
check('.nvmrc fixa Node 22.16.0',read('.nvmrc').strip()=='22.16.0')
check('.java-version fixa Java 21',read('.java-version').strip()=='21')

client_pub=read('apps/client_app/pubspec.yaml'); driver_pub=read('apps/driver_app/pubspec.yaml')
def app_version_at_least(text: str, minimum: tuple[int, int, int, int]) -> bool:
    match = re.search(r'^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$', text, re.M)
    return bool(match and tuple(int(part) for part in match.groups()) >= minimum)
check('Cliente versionado a partir de 1.0.42+46', app_version_at_least(client_pub, (1, 0, 42, 46)))
check('Motorista versionado a partir de 1.0.42+58', app_version_at_least(driver_pub, (1, 0, 42, 58)))
try: package=json.loads(read('apps/admin_panel/package.json'))
except Exception as e: package={}; failures.append(('package.json válido',str(e)))
check('Admin versionado a partir de 1.0.4', tuple(int(x) for x in str(package.get('version','0.0.0')).split('.')) >= (1,0,4))
check('Admin packageManager fixo',package.get('packageManager')=='npm@10.9.2')
check('Admin Node fixo',package.get('engines',{}).get('node')=='22.16.0')
check('Admin npm fixo',package.get('engines',{}).get('npm')=='10.9.2')
check('Admin possui typecheck',package.get('scripts',{}).get('typecheck')=='tsc --noEmit')

for app in ['client_app','driver_app']:
    props=read(f'apps/{app}/android/gradle.properties')
    gradle=read(f'apps/{app}/android/app/build.gradle.kts')
    settings=read(f'apps/{app}/android/settings.gradle.kts')
    wrapper=read(f'apps/{app}/android/gradle/wrapper/gradle-wrapper.properties')
    check(f'{app}: NDK fixo em gradle.properties','riderx.ndkVersion=28.2.13676358' in props)
    check(f'{app}: build lê NDK centralizado','providers.gradleProperty("riderx.ndkVersion").get()' in gradle)
    check(f'{app}: compileSdk 36','compileSdk = 36' in gradle)
    check(f'{app}: targetSdk 36','targetSdk = 36' in gradle)
    check(f'{app}: minSdk 24','minSdk = 24' in gradle)
    check(f'{app}: Gradle 8.13','gradle-8.13-bin.zip' in wrapper)
    check(f'{app}: AGP 8.13.2','com.android.application") version "8.13.2"' in settings)
    check(f'{app}: Kotlin 2.3.10','org.jetbrains.kotlin.android") version "2.3.10"' in settings)
    dist_match=re.search(r'distributionSha256Sum=([a-f0-9]{64})',wrapper)
    check(f'{app}: checksum da distribuição Gradle',bool(dist_match and dist_match.group(1)==tool['gradleDistributionSha256']),dist_match.group(1) if dist_match else 'ausente')
    jar_path=ROOT/f'apps/{app}/android/gradle/wrapper/gradle-wrapper.jar'
    jar_hash=hashlib.sha256(jar_path.read_bytes()).hexdigest() if jar_path.is_file() else 'ausente'
    if jar_hash==tool['gradleWrapperJarSha256']:
        check(f'{app}: wrapper JAR oficial Gradle 8.13',True)
    elif args.strict_lockfiles:
        check(f'{app}: wrapper JAR oficial Gradle 8.13',False,jar_hash)
    else:
        warn(f'{app}: wrapper JAR ainda precisa ser atualizado',f'atual={jar_hash}; execute generate_lockfiles_10_42')

ignore=read('.gitignore')
for token in ['.env','key.properties','*.jks','*.keystore','node_modules/','build/','release-output/']:
    check('.gitignore protege '+token,token in ignore)
for token in ['!**/pubspec.lock','!**/package-lock.json']:
    check('.gitignore preserva '+token,token in ignore)

# Não permitir segredos privados nos três front-ends.
for rel in ['apps/client_app/.env','apps/driver_app/.env','apps/admin_panel/.env']:
    if not (ROOT/rel).is_file(): continue
    text=read(rel)
    check(rel+' sem service role','SUPABASE_SERVICE_ROLE_KEY' not in text)
    check(rel+' sem Stripe secret',not re.search(r'(?i)(STRIPE_SECRET_KEY|sk_(live|test)_|rk_(live|test)_)',text))
    check(rel+' sem token Mapbox privado',not re.search(r'(?m)^\s*(MAPBOX_DOWNLOADS_TOKEN|VITE_MAPBOX_DOWNLOADS_TOKEN)\s*=',text))

lock_rels=['apps/client_app/pubspec.lock','apps/driver_app/pubspec.lock','apps/admin_panel/package-lock.json']
present=[rel for rel in lock_rels if (ROOT/rel).is_file()]
if present and len(present)!=len(lock_rels):
    check('lockfiles são atômicos: todos presentes ou nenhum',False,'presentes='+','.join(present))
elif not present:
    if args.strict_lockfiles: check('lockfiles obrigatórios no release',False,'execute scripts/generate_lockfiles_10_42.ps1')
    else: warn('lockfiles ainda pendentes','execute scripts/generate_lockfiles_10_42.ps1 em ambiente com Flutter e npm públicos')
else:
    check('três lockfiles presentes',True)
    for rel in lock_rels: check(rel+' não vazio',(ROOT/rel).stat().st_size>100)
    try:
        pl=json.loads(read('apps/admin_panel/package-lock.json'))
        check('package-lock versão compatível',int(pl.get('lockfileVersion',0))>=3,str(pl.get('lockfileVersion')))
        rootpkg=pl.get('packages',{}).get('',{})
        check('package-lock corresponde ao Admin 1.0.4',rootpkg.get('version')=='1.0.4',str(rootpkg.get('version')))
    except Exception as e: check('package-lock JSON válido',False,str(e))
    manifest=ROOT/'artifacts/release_candidate/LOCKFILES_MANIFEST.json'
    check('manifesto de lockfiles presente',manifest.is_file())
    if manifest.is_file():
        try:
            data=json.loads(manifest.read_text(encoding='utf-8'))
            mapped={x['path']:x['sha256'] for x in data.get('files',[])}
            for rel in lock_rels: check('hash do lockfile confere: '+rel,mapped.get(rel)==hashlib.sha256((ROOT/rel).read_bytes()).hexdigest())
        except Exception as e: check('manifesto de lockfiles válido',False,str(e))

# O baseline evolui com as etapas posteriores. Em 10.44, o gate antigo
# delega a preservação ao manifesto mais recente em vez de acusar como regressão
# as mudanças funcionais autorizadas pela própria etapa.
basefile=ROOT/'artifacts/release_candidate/STAGE_10_42_FUNCTIONAL_BASELINE.sha256'
if args.enforce_functional_baseline and (ROOT/'ETAPA_10_45_APPLIED.txt').is_file():
    result = subprocess.run(
        [sys.executable, str(ROOT/'scripts/verify_stage_10_45.py'), '--enforce-preserved'],
        cwd=ROOT,
    )
    check('baseline funcional delegado à Etapa 10.45', result.returncode == 0)
elif args.enforce_functional_baseline and (ROOT/'ETAPA_10_44_APPLIED.txt').is_file():
    evolved = subprocess.run(
        [sys.executable, str(ROOT/'scripts/verify_stage_10_44.py'), '--enforce-preserved'],
        cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
    )
    check('baseline funcional evoluído para Etapa 10.44', evolved.returncode == 0, evolved.stdout[-1600:])
elif args.enforce_functional_baseline:
    missing=[]; changed=[]
    for line in basefile.read_text(encoding='utf-8').splitlines() if basefile.is_file() else []:
        if not line.strip(): continue
        expected_hash,rel=line.split('  ',1); p=ROOT/rel
        if not p.is_file(): missing.append(rel)
        elif hashlib.sha256(p.read_bytes()).hexdigest()!=expected_hash: changed.append(rel)
    check('código funcional preservado integralmente',not missing and not changed,f'ausentes={missing[:5]} alterados={changed[:5]}')
else: warn('baseline funcional disponível','use --enforce-functional-baseline para validar o pacote da Etapa 10.42')

# Regressões de segurança e fluxo anterior.
for label,script,needle in [
 ('Etapa 10.41 continua válida','scripts/verify_hotfix_10_41_security.py','verificações aprovadas'),
 ('Hotfix 10.40.38 continua válido','scripts/verify_hotfix_10_40_38.py','15/15 checks passed'),
]:
    p=subprocess.run([sys.executable,str(ROOT/script)],cwd=ROOT,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    check(label,p.returncode==0 and needle in p.stdout,p.stdout[-1200:])

report={'stage':'10.42','releaseCandidate':'RC1.1','generatedAt':datetime.now(timezone.utc).isoformat(),'strictLockfiles':args.strict_lockfiles,'functionalBaselineEnforced':args.enforce_functional_baseline,'ok':[x[0] for x in oks],'warnings':[{'label':x,'detail':d} for x,d in warnings],'failures':[{'label':x,'detail':d} for x,d in failures]}
rp=ROOT/args.report; rp.parent.mkdir(parents=True,exist_ok=True); rp.write_text(json.dumps(report,indent=2,ensure_ascii=False)+'\n',encoding='utf-8')
for i,(label,detail) in enumerate(oks,1): print(f'[OK] {i:02d} - {label}')
for label,detail in warnings: print(f'[WARN] {label}'+(f' — {detail}' if detail else ''))
for label,detail in failures: print(f'[FAIL] {label}'+(f' — {detail}' if detail else ''))
print(f'\nResultado: {len(oks)} aprovadas, {len(warnings)} avisos, {len(failures)} falhas.')
raise SystemExit(1 if failures else 0)
