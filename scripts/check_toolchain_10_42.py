#!/usr/bin/env python3
"""Confere o toolchain local contra riderx-toolchain.lock.json."""
from __future__ import annotations
import argparse, json, re, shutil, subprocess, sys
from datetime import datetime, timezone
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
LOCK=ROOT/'riderx-toolchain.lock.json'

def run(cmd:list[str])->tuple[int,str]:
    try:
        p=subprocess.run(cmd,cwd=ROOT,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=45)
        return p.returncode,p.stdout.strip()
    except (OSError,subprocess.TimeoutExpired) as e:
        return 127,str(e)

def version_tuple(value:str)->tuple[int,...]:
    return tuple(int(x) for x in re.findall(r'\d+',value)[:4])

def main()->int:
    ap=argparse.ArgumentParser()
    ap.add_argument('--strict',action='store_true',help='falha se uma ferramenta estiver ausente ou divergente')
    ap.add_argument('--report',default='artifacts/release_candidate/toolchain-check.json')
    args=ap.parse_args()
    expected=json.loads(LOCK.read_text(encoding='utf-8'))
    results=[]; errors=[]; warnings=[]
    def add(name,expected_value,actual,ok,required=True,detail=''):
        item={'name':name,'expected':str(expected_value),'actual':actual,'ok':bool(ok),'required':required,'detail':detail}
        results.append(item)
        if not ok:
            msg=f'{name}: esperado {expected_value}; encontrado {actual or "ausente"}'
            (errors if args.strict and required else warnings).append(msg)

    flutter_cmd=None
    if shutil.which('fvm'):
        flutter_cmd=['fvm','flutter']
    elif shutil.which('flutter'):
        flutter_cmd=['flutter']
    if flutter_cmd:
        rc,out=run(flutter_cmd+['--version'])
        fm=re.search(r'Flutter\s+(\d+\.\d+\.\d+)',out)
        dm=re.search(r'Dart\s+(\d+\.\d+\.\d+)',out)
        add('Flutter',expected['flutter'],fm.group(1) if fm else out[:120],rc==0 and fm and fm.group(1)==expected['flutter'])
        add('Dart',expected['dart'],dm.group(1) if dm else 'não identificado',rc==0 and dm and dm.group(1)==expected['dart'])
    else:
        add('Flutter',expected['flutter'],'ausente',False)
        add('Dart',expected['dart'],'ausente',False)

    for name,cmd,key,pattern in [
        ('Node.js',['node','--version'],'node',r'v?(\d+\.\d+\.\d+)'),
        ('npm',['npm','--version'],'npm',r'(\d+\.\d+\.\d+)'),
    ]:
        if shutil.which(cmd[0]):
            rc,out=run(cmd); m=re.search(pattern,out)
            actual=m.group(1) if m else out[:120]
            add(name,expected[key],actual,rc==0 and actual==expected[key])
        else: add(name,expected[key],'ausente',False)

    if shutil.which('java'):
        rc,out=run(['java','-version']); m=re.search(r'version\s+"(\d+)',out)
        actual=m.group(1) if m else out[:120]
        add('Java',expected['java'],actual,rc==0 and actual==expected['java'])
    else: add('Java',expected['java'],'ausente',False)

    # Pins do repositório, independentes das ferramentas instaladas.
    files={
      'Gradle client':'apps/client_app/android/gradle/wrapper/gradle-wrapper.properties',
      'Gradle driver':'apps/driver_app/android/gradle/wrapper/gradle-wrapper.properties',
      'AGP client':'apps/client_app/android/settings.gradle.kts',
      'AGP driver':'apps/driver_app/android/settings.gradle.kts',
      'Kotlin client':'apps/client_app/android/settings.gradle.kts',
      'Kotlin driver':'apps/driver_app/android/settings.gradle.kts',
      'NDK client':'apps/client_app/android/gradle.properties',
      'NDK driver':'apps/driver_app/android/gradle.properties',
    }
    for label,rel in files.items():
        text=(ROOT/rel).read_text(encoding='utf-8',errors='ignore')
        if label.startswith('Gradle'): exp=expected['gradle']; pat=r'gradle-([0-9.]+)-bin\.zip'
        elif label.startswith('AGP'): exp=expected['androidGradlePlugin']; pat=r'com\.android\.application"\) version "([0-9.]+)"'
        elif label.startswith('Kotlin'): exp=expected['kotlin']; pat=r'org\.jetbrains\.kotlin\.android"\) version "([0-9.]+)"'
        else: exp=expected['androidNdk']; pat=r'riderx\.ndkVersion=([0-9.]+)'
        m=re.search(pat,text); actual=m.group(1) if m else 'não identificado'
        add(label,exp,actual,actual==str(exp))

    import hashlib
    for app in ['client_app','driver_app']:
        prop_rel=f'apps/{app}/android/gradle/wrapper/gradle-wrapper.properties'
        prop_text=(ROOT/prop_rel).read_text(encoding='utf-8',errors='ignore')
        dist_match=re.search(r'distributionSha256Sum=([a-f0-9]{64})',prop_text)
        actual_dist=dist_match.group(1) if dist_match else 'ausente'
        add(f'Gradle distribution SHA {app}',expected['gradleDistributionSha256'],actual_dist,actual_dist==expected['gradleDistributionSha256'])
        jar=ROOT/f'apps/{app}/android/gradle/wrapper/gradle-wrapper.jar'
        actual_jar=hashlib.sha256(jar.read_bytes()).hexdigest() if jar.is_file() else 'ausente'
        add(f'Gradle wrapper JAR {app}',expected['gradleWrapperJarSha256'],actual_jar,actual_jar==expected['gradleWrapperJarSha256'])

    report={'stage':'10.42','strict':args.strict,'generatedAt':datetime.now(timezone.utc).isoformat(),'results':results,'warnings':warnings,'errors':errors}
    rp=ROOT/args.report; rp.parent.mkdir(parents=True,exist_ok=True); rp.write_text(json.dumps(report,indent=2,ensure_ascii=False)+'\n',encoding='utf-8')
    for item in results:
        prefix='OK' if item['ok'] else ('FAIL' if args.strict and item['required'] else 'WARN')
        print(f'[{prefix}] {item["name"]}: esperado {item["expected"]}; encontrado {item["actual"]}')
    print(f'\nResultado: {sum(1 for x in results if x["ok"])}/{len(results)} itens compatíveis.')
    return 1 if errors else 0
if __name__=='__main__': raise SystemExit(main())
