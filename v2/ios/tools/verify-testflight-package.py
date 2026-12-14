"""Verify all TestFlight signatures with Apple's tools; no private key required."""
from pathlib import Path
from datetime import datetime,timezone
import hashlib,json,os,plistlib,subprocess,sys,tempfile,zipfile
from testflight_package import *

def command(*args):
 result=subprocess.run(args,capture_output=True,timeout=90)
 require(result.returncode==0,'Apple package verification failed: '+args[0])
 return result.stdout

def verify(source,expected,expected_certificate,release):
 release=release_identity(release)
 raw=source.read_bytes();require(hashlib.sha256(raw).hexdigest()==expected,'Signed package digest differs')
 config_dir=Path(__file__).resolve().parents[1]/'Config'
 with tempfile.TemporaryDirectory(prefix='voxora-testflight-verify-') as directory:
  root=Path(directory)
  with zipfile.ZipFile(source) as archive:
   bundles=inventory(archive,release,signed=True)
   archive.extractall(root)
   for entry in archive.infolist():
    path=root/entry.filename
    if path.is_file() and entry.external_attr>>16&0o111:os.chmod(path,0o700)
  app=root/bundles[MAIN][0]
  command('codesign','--verify','--deep','--strict',str(app))
  verified=[]
  for identifier,(prefix,info) in bundles.items():
   bundle=root/prefix
   command('codesign','--verify','--strict',str(bundle))
   entitlements=plistlib.loads(command('codesign','--display','--entitlements',':-',str(bundle)))
   require(entitlements==requested_entitlements(config_dir,identifier),'Signed bundle entitlement policy differs')
   profile=plistlib.loads(command('security','cms','-D','-i',str(bundle/'embedded.mobileprovision')))
   certificate_prefix=root/(identifier+'-cert-')
   command('codesign','--display','--extract-certificates='+str(certificate_prefix),str(bundle))
   certificate=Path(str(certificate_prefix)+'0').read_bytes()
   require(hashlib.sha256(certificate).hexdigest()==expected_certificate,'Unexpected signing certificate')
   validate_profile(profile,identifier,certificate)
   require(profile['ExpirationDate'].replace(tzinfo=timezone.utc)>datetime.now(timezone.utc),'Expired profile')
   for name,value in entitlements.items():require(allowed_value(value,profile['Entitlements'].get(name)),'Unauthorized entitlement')
   command('openssl','x509','-inform','DER','-in',str(certificate_prefix)+'0','-checkend','0','-noout')
   verified.append(identifier)
  return dict(**release,sha256=expected,signer_sha256=expected_certificate,
   macos_signature_verified=True,verified_bundles=verified,app_store_profiles=True,private_key_imported=False)

if __name__=='__main__':
 manifest=json.loads(Path(sys.argv[5]).read_text())
 release={'bundle_id':manifest['main_bundle_id'],'build':str(manifest['build']),'version':manifest['version']}
 report=verify(Path(sys.argv[1]),sys.argv[2],sys.argv[3],release);Path(sys.argv[4]).write_text(json.dumps(report,indent=2))
 print('Apple verified the main application and both extensions; no private signing key was imported.')
