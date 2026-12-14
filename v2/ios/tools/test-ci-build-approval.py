import hashlib,importlib.util,io,json,plistlib,unittest,zipfile
from pathlib import Path
spec=importlib.util.spec_from_file_location('ci_approval',Path(__file__).with_name('approve-ci-build.py'))
module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)

def archive(files):
 out=io.BytesIO()
 with zipfile.ZipFile(out,'w') as z:
  for name,value in files.items():z.writestr(name,value)
 return out.getvalue()

class ApprovalEvidenceTests(unittest.TestCase):
 def setUp(self):
  self.ipa=archive({'Payload/VOXORA.app/Info.plist':plistlib.dumps(dict(CFBundleIdentifier='com.starryxhs.airsim',CFBundleVersion='200158',CFBundleShortVersionString='2.0.0'))})
  self.workflow=b'reviewed pinned workflow'
  self.config=dict(public_commit='a'*40,source_revision='b'*40,branch='reviewed',build='200158',source_sha256={'file':'c'*64},
   workflow_sha256=hashlib.sha256(self.workflow).hexdigest(),minimum_tests=144)
  self.run=dict(id=123,status='completed',conclusion='success',event='workflow_dispatch',head_sha='a'*40,head_branch='reviewed',
   path=module.WORKFLOW,repository=dict(full_name=module.REPOSITORY,id=module.REPOSITORY_ID))
  self.manifest=dict(source_revision='b'*40,build='200158',file_sha256={'file':'c'*64})
  self.info=dict(public_commit='a'*40,source_revision='b'*40,build='200158',validation_scope='security',signed=False)
  self.tests=dict(result='Passed',failedTests=0,skippedTests=0,passedTests=144,devicesAndConfigurations=[dict(device=dict(deviceName='iPhone 16 Pro Max',osVersion='27.2'))])
 def evidence(self):
  raw=archive({'build/build-info.json':json.dumps(self.info),'build/tests-summary.json':json.dumps(self.tests),
   'build/'+('Voxora' if self.config.get('bundle_id')=='com.voxora.ios' else 'AirSIMCloudV2')+'-BUILD-ONLY-unsigned.ipa':self.ipa})
  return raw,dict(name='Voxora-iOS-27-audit' if self.config.get('bundle_id')=='com.voxora.ios' else 'AirSIM-iOS-27-audit',expired=False,workflow_run=dict(id=123),digest='sha256:'+hashlib.sha256(raw).hexdigest())
 def check(self,raw=None,artifact=None,ipa=None):
  original,metadata=self.evidence()
  return module.verify_evidence(self.config,self.run,artifact or metadata,original if raw is None else raw,self.ipa if ipa is None else ipa,self.manifest,self.workflow)
 def test_approved_original_build(self):
  self.assertEqual(self.check(),dict(bundle_id='com.starryxhs.airsim',build='200158',version='2.0.0'))
 def test_repository_rename_keeps_the_original_numeric_identity(self):
  self.run['repository']['id']=module.REPOSITORY_ID+1
  with self.assertRaises(ValueError):self.check()
  self.run['repository']['id']=module.REPOSITORY_ID
  self.run['repository']['full_name']='2017754545/Other'
  with self.assertRaises(ValueError):self.check()
 def test_unsuccessful_or_other_ci_cannot_approve(self):
  for field,value in [('conclusion','failure'),('head_sha','d'*40),('event','pull_request'),('head_branch','unreviewed')]:
   with self.subTest(field=field):
    before=self.run[field];self.run[field]=value
    with self.assertRaises(ValueError):self.check()
    self.run[field]=before
 def test_download_and_signing_input_must_match_original_artifact(self):
  with self.assertRaises(ValueError):self.check(raw=b'changed archive')
  with self.assertRaises(ValueError):self.check(ipa=self.ipa+b'changed')
 def test_failed_skipped_or_incomplete_tests_cannot_approve(self):
  for field,value in [('failedTests',1),('skippedTests',1),('passedTests',143),('runtimeWarnings',['warning'])]:
   before=self.tests.copy();self.tests[field]=value
   with self.assertRaises(ValueError):self.check()
   self.tests=before
 def test_source_workflow_and_manifest_are_separately_pinned(self):
  self.manifest['file_sha256']={'other':'d'*64}
  with self.assertRaises(ValueError):self.check()
  self.manifest['file_sha256']=self.config['source_sha256'];self.workflow=b'changed workflow'
  with self.assertRaises(ValueError):self.check()
 def test_build_version_mismatch_cannot_approve(self):
  self.info['build']='200159'
  with self.assertRaises(ValueError):self.check()
 def test_testflight_requires_both_exact_extensions(self):
  self.config['bundle_id']='com.voxora.ios'
  info=dict(CFBundleIdentifier='com.voxora.ios',CFBundleVersion='200158',CFBundleShortVersionString='2.0.0')
  files={'Payload/Voxora.app/Info.plist':plistlib.dumps(info)}
  for name,point in [('widgets','com.apple.widgetkit-extension'),('notifications','com.apple.usernotifications.service')]:
   extension=dict(info,CFBundleIdentifier='com.voxora.ios.'+name,NSExtension=dict(NSExtensionPointIdentifier=point))
   files['Payload/Voxora.app/PlugIns/'+name+'.appex/Info.plist']=plistlib.dumps(extension)
  self.ipa=archive(files)
  self.assertEqual(self.check()['bundle_id'],'com.voxora.ios')
  del files['Payload/Voxora.app/PlugIns/widgets.appex/Info.plist'];self.ipa=archive(files)
  with self.assertRaises(ValueError):self.check()
 def test_legacy_approval_still_rejects_extensions(self):
  self.ipa=archive({'Payload/VOXORA.app/Info.plist':plistlib.dumps(dict(CFBundleIdentifier='com.starryxhs.airsim',CFBundleVersion='200158',CFBundleShortVersionString='2.0.0')),
   'Payload/VOXORA.app/PlugIns/other.appex/Info.plist':plistlib.dumps({})})
  with self.assertRaises(ValueError):self.check()

if __name__=='__main__':unittest.main()
