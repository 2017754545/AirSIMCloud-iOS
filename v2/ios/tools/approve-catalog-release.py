"""Approve a pinned release after independent source and platform verification.

Usage: approve-catalog-release.py EXTERNAL_TRUST_CONFIG APPROVAL_OUTPUT
Trust configuration fixes the exact artifact, reviewed source manifest, builder
identity and verification evidence. It is never supplied by the artifact.
"""
import base64,hashlib,importlib.util,io,json,os,re,shlex,sys,tarfile,time,urllib.request,zipfile
from pathlib import Path,PurePosixPath
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from build_approval import DOMAIN,verify_approval
spec=importlib.util.spec_from_file_location('ci_approval',Path(__file__).with_name('approve-ci-build.py'))
ci=importlib.util.module_from_spec(spec);spec.loader.exec_module(ci)

def api(repo,path,token):
    ci.require(repo in ('Voxora-cloud','Voxora-iOS') and path.startswith('/') and not path.startswith('//'),'invalid evidence repository')
    url='https://api.github.com/repos/2017754545/'+repo+path
    request=urllib.request.Request(url,headers={'Authorization':'Bearer '+token,'Accept':'application/vnd.github+json','User-Agent':'VOXORA-offline-release-approval'})
    with urllib.request.urlopen(request,timeout=45) as response:
        ci.require(response.status==200 and response.geturl()==url,'unexpected evidence response')
        raw=response.read(4*1024*1024+1);ci.require(len(raw)<=4*1024*1024,'evidence exceeds limit');return json.loads(raw)

def verify_ios(config,item,raw,token,public):
    evidence=config['evidence'];run=api('Voxora-iOS','/actions/runs/'+str(evidence['run_id']),token)
    ci.require(run['status']=='completed' and run['conclusion']=='success' and run['event']=='workflow_dispatch'
        and run['path']=='.github/workflows/ios-verify-private.yml' and run['head_sha']==evidence['commit']
        and run.get('repository',{}).get('id')==ci.REPOSITORY_ID
        and run.get('repository',{}).get('full_name')==ci.REPOSITORY,'signature verification did not pass')
    artifact=api('Voxora-iOS','/actions/artifacts/'+str(evidence['artifact_id']),token)
    archive=ci.read_file(evidence['archive'],1000000)
    ci.require(artifact['name']=='Voxora-signed-verification' and not artifact['expired'] and artifact['workflow_run']['id']==run['id']
        and artifact['digest']=='sha256:'+hashlib.sha256(archive).hexdigest(),'signature evidence digest differs')
    checker=api('Voxora-iOS','/contents/v2/ios/tools/verify-signed-package.py?ref='+evidence['commit'],token)
    ci.require(hashlib.sha256(base64.b64decode(checker['content'])).hexdigest()==evidence['checker_sha256'],'signature checker is not trusted')
    with zipfile.ZipFile(io.BytesIO(archive)) as z:
        ci.require(z.namelist()==['signed-verification.json'] and z.getinfo('signed-verification.json').file_size<65536,'invalid signature report')
        report=json.loads(z.read('signed-verification.json'))
    ci.require(report['signature_verified'] is True and report['sha256']==item['sha256'] and str(report['build'])==str(item['build'])
        and report['bundle_id']==item['app_id'] and report['signer_sha256']==config['signer_sha256'],'final Apple signature does not match the approved release')
    unsigned=ci.read_file(evidence['unsigned_ipa'],256*1024*1024)
    approval=verify_approval(ci.read_file(evidence['signing_approval'],65536),public,'ios-signing',hashlib.sha256(unsigned).hexdigest(),len(unsigned))
    ci.require(approval['source_revision']==item['revision'] and approval['claims']=={'bundle_id':item['app_id'],'build':str(item['build']),'version':item['version']},'original build approval differs')

def verify_builder(config,item,raw):
    import paramiko
    evidence=config['evidence'];builder=evidence['builder']
    client=paramiko.SSHClient();client.load_system_host_keys();client.set_missing_host_key_policy(paramiko.RejectPolicy())
    client.connect(builder['host'],username=builder['user'],key_filename=str(ci.external(builder['ssh_key'])),allow_agent=False,look_for_keys=False,timeout=8)
    try:
        with client.open_sftp() as sftp:
            for name,digest in config['source_sha256'].items():
                with sftp.open(evidence['source_root']+'/'+name,'rb') as source:
                    ci.require(hashlib.sha256(source.read()).hexdigest()==digest,'builder source differs from reviewed input')
            with sftp.open(evidence['artifact'],'rb') as source:
                ci.require(hashlib.sha256(source.read()).hexdigest()==item['sha256'],'builder artifact differs')
        if item['platform']=='android':
            command=['docker','run','--rm','--network','none','--read-only','--cap-drop','ALL','--security-opt','no-new-privileges:true',
                '-v',evidence['artifact']+':/input.apk:ro','-v','/usr/lib/jvm/java-17-openjdk-amd64:/opt/jdk:ro',
                '-v','/etc/java-17-openjdk:/etc/java-17-openjdk:ro','-e','JAVA_HOME=/opt/jdk',
                '--entrypoint','/opt/android-sdk-linux/build-tools/35.0.0/apksigner',evidence['toolchain_image'],'verify','--print-certs','/input.apk']
            _,stdout,stderr=client.exec_command(shlex.join(command),timeout=60)
            text=stdout.read().decode()+stderr.read().decode();ci.require(stdout.channel.recv_exit_status()==0,'Android signer verification failed')
            certs=re.findall(r'Signer #[0-9]+ certificate SHA-256 digest: ([a-fA-F0-9]{64})',text)
            ci.require(len(certs)==1 and certs[0].lower()==config['signer_sha256'],'Android release signer differs')
        else:
            with tarfile.open(fileobj=io.BytesIO(raw),mode='r:gz') as z:
                files=z.getmembers();ci.require(len(files)<1000 and all(m.isfile() and not PurePosixPath(m.name).is_absolute()
                    and '..' not in PurePosixPath(m.name).parts and m.size<32*1024*1024 for m in files),'unsafe Linux package')
                binary=z.extractfile('usr/bin/voxora-cloud-u30air-v2').read()
            ci.require(hashlib.sha256(binary).hexdigest()==evidence['binary_sha256'] and binary[:6]==b'\x7fELF\x02\x01'
                and int.from_bytes(binary[18:20],'little')==183 and item['revision'].encode() in binary,'Linux binary or architecture differs')
    finally:client.close()

def issue(config_path,output):
    config=json.loads(ci.read_file(ci.external(config_path),262144,private=True));item=config['release']
    ci.require(item['platform'] in ('ios','android','u30air') and re.fullmatch(r'[a-f0-9]{40}',item['revision']),'invalid reviewed release')
    raw=ci.read_file(config['artifact'],1073741824)
    ci.require(len(raw)==item['bytes'] and hashlib.sha256(raw).hexdigest()==item['sha256'],'artifact differs from the pinned reviewed output')
    token=ci.read_file(ci.external(config['github_token_file']),4096,private=True).decode('utf-8-sig').strip()
    source=api('Voxora-cloud','/contents/SOURCE.json?ref='+config['source_manifest_commit'],token)
    manifest=json.loads(base64.b64decode(source['content']))
    ci.require(manifest['source_revision']==item['revision'],'reviewed source revision differs')
    prefix=config['source_prefix']
    ci.require(prefix in ('v2/android/','v2/u30air/','') and config['source_sha256'],'reviewed component inputs are required')
    for name,digest in config['source_sha256'].items():
        ci.require(manifest['file_sha256'].get(prefix+name)==digest,'source manifest differs from reviewed component inputs')
    public=ci.read_file(ci.external(config['issuer_public_key']),4096)
    if item['platform']=='ios':verify_ios(config,item,raw,token,public)
    else:verify_builder(config,item,raw)
    method={'ios':'ios-codesign','android':'android-apksigner','u30air':'reviewed-linux-build'}[item['platform']]
    now=int(time.time()*1000)
    value=dict(schema=1,purpose='release-catalog',source_revision=item['revision'],build_identity=config['build_identity'],
        artifact_sha256=item['sha256'],artifact_bytes=item['bytes'],issued_at=now,expires_at=now+86400000,
        claims=dict(release=item,verification=dict(method=method,signer_sha256=config['signer_sha256'],verified=True)))
    key=serialization.load_pem_private_key(ci.read_file(ci.external(config['issuer_private_key']),4096,private=True),password=None)
    ci.require(isinstance(key,Ed25519PrivateKey) and key.public_key().public_bytes(serialization.Encoding.PEM,serialization.PublicFormat.SubjectPublicKeyInfo)==public,'approval issuer differs from pinned trust')
    payload=json.dumps(value,ensure_ascii=False,separators=(',',':'),allow_nan=False).encode();enc=lambda b:base64.urlsafe_b64encode(b).decode().rstrip('=')
    with os.fdopen(os.open(output,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600),'w',encoding='utf-8') as target:
        json.dump(dict(payload=enc(payload),signature=enc(key.sign(DOMAIN+payload))),target);target.flush();os.fsync(target.fileno())
    print(json.dumps(dict(approved=True,platform=item['platform'],build=item['build'],sha256=item['sha256'])))

if __name__=='__main__':
    if len(sys.argv)!=3:raise SystemExit(__doc__)
    issue(sys.argv[1],sys.argv[2])
