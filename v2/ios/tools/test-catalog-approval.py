import base64,hashlib,importlib.util,io,json,tempfile,time,unittest,zipfile
from pathlib import Path
from unittest.mock import patch
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
spec=importlib.util.spec_from_file_location('catalog_approval',Path(__file__).with_name('approve-catalog-release.py'))
module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)

class CatalogApprovalTests(unittest.TestCase):
 def setUp(self):
  self.folder=tempfile.TemporaryDirectory();self.addCleanup(self.folder.cleanup);self.root=Path(self.folder.name)
  self.key=Ed25519PrivateKey.generate();self.public=self.key.public_key().public_bytes(serialization.Encoding.PEM,serialization.PublicFormat.SubjectPublicKeyInfo)
  self.raw=b'fixture signed artifact';self.item=dict(platform='ios',revision='a'*40,build=200158,version='2.0.0',app_id='com.starryxhs.airsim',sha256=hashlib.sha256(self.raw).hexdigest())
  self.report=dict(signature_verified=True,sha256=self.item['sha256'],build='200158',bundle_id=self.item['app_id'],signer_sha256='b'*64)
  self.run=dict(id=7,status='completed',conclusion='success',event='workflow_dispatch',path='.github/workflows/ios-verify-private.yml',head_sha='c'*40,
   repository=dict(id=module.ci.REPOSITORY_ID,full_name=module.ci.REPOSITORY))
  self.unsigned=self.root/'unsigned.ipa';self.unsigned.write_bytes(b'fixture original unsigned bytes')
  now=int(time.time()*1000);payload=dict(schema=1,purpose='ios-signing',source_revision='a'*40,build_identity='fixture:ci:123',
   artifact_sha256=hashlib.sha256(self.unsigned.read_bytes()).hexdigest(),artifact_bytes=self.unsigned.stat().st_size,issued_at=now,expires_at=now+60000,
   claims=dict(bundle_id=self.item['app_id'],build='200158',version='2.0.0'))
  data=json.dumps(payload,ensure_ascii=False,separators=(',',':')).encode();enc=lambda b:base64.urlsafe_b64encode(b).decode().rstrip('=')
  self.approval=self.root/'approval.json';self.approval.write_text(json.dumps(dict(payload=enc(data),signature=enc(self.key.sign(module.DOMAIN+data)))))
  self.archive=self.root/'signature.zip';self.checker=b'fixture trusted checker'
  self.config=dict(signer_sha256='b'*64,evidence=dict(run_id=7,commit='c'*40,artifact_id=8,archive=str(self.archive),checker_sha256=hashlib.sha256(self.checker).hexdigest(),unsigned_ipa=str(self.unsigned),signing_approval=str(self.approval)))
 def check(self):
  with zipfile.ZipFile(self.archive,'w') as z:z.writestr('signed-verification.json',json.dumps(self.report))
  artifact=dict(name='AirSIM-signed-verification',expired=False,workflow_run=dict(id=7),digest='sha256:'+hashlib.sha256(self.archive.read_bytes()).hexdigest())
  def api(repo,path,token):
   if path.startswith('/actions/runs/'):return self.run
   if path.startswith('/actions/artifacts/'):return artifact
   return dict(content=base64.b64encode(self.checker).decode())
  with patch.object(module,'api',side_effect=api):module.verify_ios(self.config,self.item,self.raw,'fixture-token',self.public)
 def test_exact_native_approval_and_final_signature_evidence(self):self.check()
 def test_failed_or_unreviewed_signature_job_is_rejected(self):
  for field,value in [('conclusion','failure'),('head_sha','d'*40),('event','pull_request')]:
   before=self.run[field];self.run[field]=value
   with self.assertRaises(ValueError):self.check()
   self.run[field]=before
 def test_different_signer_or_artifact_is_rejected(self):
  for field,value in [('signer_sha256','d'*64),('sha256','e'*64),('signature_verified',False),('build','200159')]:
   before=self.report[field];self.report[field]=value
   with self.assertRaises(ValueError):self.check()
   self.report[field]=before
 def test_changed_original_build_is_rejected(self):
  self.unsigned.write_bytes(b'substituted unsigned build')
  with self.assertRaises(ValueError):self.check()
 def test_changed_checker_is_rejected(self):
  self.config['evidence']['checker_sha256']='f'*64
  with self.assertRaises(ValueError):self.check()
 def test_other_approval_key_is_rejected(self):
  self.public=Ed25519PrivateKey.generate().public_key().public_bytes(serialization.Encoding.PEM,serialization.PublicFormat.SubjectPublicKeyInfo)
  with self.assertRaises(Exception):self.check()

if __name__=='__main__':unittest.main()
