"""Sign only the independently approved Voxora TestFlight app and its two extensions.

Usage: sign-testflight-local.py UNSIGNED_IPA OUTPUT_IPA PROTECTED_CONFIG APPROVAL
All credentials and signing outputs must remain outside a Git checkout.
"""
from pathlib import Path
from datetime import datetime,timezone
import hashlib,json,plistlib,subprocess,sys,tempfile,zipfile
from cryptography import x509
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.serialization import pkcs12
from cryptography.x509.oid import ObjectIdentifier
from build_approval import verify_approval
from testflight_package import *

def external(path):
 path=Path(path).resolve();require(not any((parent/'.git').exists() for parent in [path,*path.parents]),'Signing inputs must stay outside Git');return path

def sign(source,destination,config_path,approval_path):
 config_path=external(config_path);destination=external(destination)
 require(not destination.exists(),'Published signed packages cannot be replaced')
 config=json.loads(config_path.read_text(encoding='utf-8-sig'))
 root=external(config['credential_directory']);config_dir=Path(__file__).resolve().parents[1]/'Config'
 raw=Path(source).read_bytes();require(0<len(raw)<=256*1024*1024,'Invalid package size')
 proof=verify_approval(Path(approval_path).read_bytes(),external(config['approval_public_key']).read_bytes(),'ios-signing',hashlib.sha256(raw).hexdigest(),len(raw))
 require(proof['claims']=={'bundle_id':MAIN,'build':'200161','version':'2.0.3'},'Approval does not cover TestFlight identity')
 password=(root/'distribution.password').read_text().strip()
 key,certificate,chain=pkcs12.load_key_and_certificates((root/'distribution.p12').read_bytes(),password.encode())
 require(key is not None and certificate is not None and certificate.not_valid_after_utc>datetime.now(timezone.utc),'Invalid distribution identity')
 cert=certificate.public_bytes(serialization.Encoding.DER)
 require(cert==(root/'distribution.cer').read_bytes(),'Distribution certificate pin differs')
 with tempfile.TemporaryDirectory(prefix='testflight-sign-',dir=root) as directory:
  temp=Path(directory);input_path=temp/'approved.ipa';input_path.write_bytes(raw)
  with zipfile.ZipFile(input_path) as archive:inventory(archive)
  # A short-lived owner-only PEM keeps passwords off the process command line.
  identity=temp/'identity.pem';identity.write_bytes(key.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,serialization.NoEncryption()))
  public_certificate=temp/'certificate.pem';public_certificate.write_bytes(certificate.public_bytes(serialization.Encoding.PEM)+b''.join(c.public_bytes(serialization.Encoding.PEM) for c in chain or []))
  ent_dir=temp/'entitlements';ent_dir.mkdir();expected={};profiles={}
  for identifier,(label,_,_) in TARGETS.items():
   path=root/(label+'.mobileprovision')
   result=subprocess.run([config['openssl'],'cms','-verify','-inform','DER','-in',str(path),'-CAfile',str(root/'apple-root.pem'),'-purpose','any','-signer',str(temp/(label+'-signer.pem'))],capture_output=True,timeout=30)
   require(result.returncode==0,'Provisioning CMS or Apple trust chain failed')
   signer=x509.load_pem_x509_certificate((temp/(label+'-signer.pem')).read_bytes())
   signer.extensions.get_extension_for_oid(ObjectIdentifier('1.2.840.113635.100.6.58'))
   profile=plistlib.loads(result.stdout);validate_profile(profile,identifier,cert)
   require(profile['ExpirationDate'].replace(tzinfo=timezone.utc)>datetime.now(timezone.utc),'Expired provisioning profile')
   entitlements=requested_entitlements(config_dir,identifier)
   for name,value in entitlements.items():require(allowed_value(value,profile['Entitlements'].get(name)),'Profile does not authorize '+name)
   (ent_dir/(path.name+'.entitlements')).write_bytes(plistlib.dumps(entitlements))
   expected[identifier]=entitlements;profiles[identifier]=path.read_bytes()
  require(hashlib.sha256(Path(config['zsign']).read_bytes()).hexdigest()==config['zsign_sha256'],'Local signer binary differs')
  command=[config['zsign'],'-q','-f','-k',str(identity),'-c',str(public_certificate),'-e',str(ent_dir),'-t',str(temp)]
  for label,_,_ in TARGETS.values():command.extend(['-m',str(root/(label+'.mobileprovision'))])
  staged=temp/'signed.ipa';command.extend(['-z','9','-o',str(staged),str(input_path)])
  result=subprocess.run(command,capture_output=True,timeout=180)
  (root/'testflight-signing.log').write_bytes(result.stdout+b'\n'+result.stderr)
  require(result.returncode==0 and staged.is_file(),'Local signing failed; inspect protected log')
  with zipfile.ZipFile(staged) as archive:
   bundles=inventory(archive,signed=True)
   for identifier,(prefix,info) in bundles.items():
    require(archive.read(prefix+'embedded.mobileprovision')==profiles[identifier],'Embedded profile differs')
    require(macho_entitlements(archive.read(prefix+info['CFBundleExecutable']))==expected[identifier],'Signed entitlements differ for '+identifier)
    require(prefix+'_CodeSignature/CodeResources' in archive.namelist(),'Missing signed resources')
  destination.parent.mkdir(exist_ok=True,parents=True);destination.write_bytes(staged.read_bytes())
 report={'bundle_id':MAIN,'version':'2.0.3','build':'200161','source_revision':proof['source_revision'],'build_identity':proof['build_identity'],
  'source_sha256':hashlib.sha256(raw).hexdigest(),'signed_sha256':hashlib.sha256(destination.read_bytes()).hexdigest(),'signed_package':str(destination),
  'signer_sha256':hashlib.sha256(cert).hexdigest(),'extensions':list(TARGETS)[1:],'local_entitlements_verified':True,'macos_signature_verified':False,'private_key_uploaded':False}
 destination.with_suffix('.json').write_text(json.dumps(report,indent=2));print(json.dumps(report))

if __name__=='__main__':sign(*map(Path,sys.argv[1:]))
