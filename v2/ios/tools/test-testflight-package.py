import io,plistlib,unittest,zipfile
from pathlib import Path
from testflight_package import *

class TestFlightPolicyTests(unittest.TestCase):
 def package(self,omit=None,extra=None):
  result=io.BytesIO()
  with zipfile.ZipFile(result,'w') as z:
   for identifier,(_,_,point) in TARGETS.items():
    if identifier==omit:continue
    prefix='Payload/Voxora.app/' if identifier==MAIN else 'Payload/Voxora.app/PlugIns/'+identifier+'.appex/'
    info=dict(CFBundleIdentifier=identifier,CFBundleVersion='200160',CFBundleShortVersionString='2.0.2',VoxoraDistribution='testflight')
    if point:info['NSExtension']={'NSExtensionPointIdentifier':point}
    z.writestr(prefix+'Info.plist',plistlib.dumps(info))
   if extra:z.writestr(extra,b'forbidden')
  return zipfile.ZipFile(result)
 def test_exact_main_and_both_extensions(self):
  with self.package() as z:self.assertEqual(set(inventory(z)),set(TARGETS))
 def test_missing_widget_or_notification_is_rejected(self):
  for name in list(TARGETS)[1:]:
   with self.package(omit=name) as z:
    with self.assertRaises(ValueError):inventory(z)
 def test_private_material_and_traversal_are_rejected(self):
  for name in ['Payload/Voxora.app/AuthKey.p8','../escape','Payload/Voxora.app/../escape']:
   with self.package(extra=name) as z:
    with self.assertRaises(ValueError):inventory(z)
 def test_profile_wildcards_do_not_authorize_other_values(self):
  self.assertTrue(allowed_value(['webcredentials:airsim.bg5ipl.top'],'*'))
  self.assertTrue(allowed_value('HWUA93HFW5.com.voxora.ios.shared',['HWUA93HFW5.*']))
  self.assertFalse(allowed_value('OTHER.com.voxora.ios.shared',['HWUA93HFW5.*']))
  self.assertFalse(allowed_value(True,'*'))
  self.assertFalse(allowed_value(['other.group'],['group.com.voxora.ios']))
 def test_widget_has_no_shared_message_keychain(self):
  config=Path(__file__).resolve().parents[1]/'Config'
  for name in TARGETS:
   ent=requested_entitlements(config,name)
   self.assertEqual(ent['keychain-access-groups'][0],TEAM+'.'+name)
   self.assertEqual(TEAM+'.com.voxora.ios.shared' in ent['keychain-access-groups'],name!=MAIN+'.widgets')

if __name__=='__main__':unittest.main()
