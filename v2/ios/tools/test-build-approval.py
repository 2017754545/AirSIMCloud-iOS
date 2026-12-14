"""Pure approval verification tests; no Apple key or signing operation is used."""
import base64,hashlib,json,time,unittest,runpy
from pathlib import Path
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from build_approval import verify_approval,DOMAIN

class BuildApproval(unittest.TestCase):
    def setUp(self):
        self.private=Ed25519PrivateKey.generate();self.public=self.private.public_key().public_bytes(serialization.Encoding.PEM,serialization.PublicFormat.SubjectPublicKeyInfo)
        self.data=b'ordinary unsigned fixture';self.digest=hashlib.sha256(self.data).hexdigest();self.now=int(time.time()*1000)
        self.value=dict(schema=1,purpose='ios-signing',source_revision='a'*40,build_identity='fixture:reviewed-build',artifact_sha256=self.digest,
            artifact_bytes=len(self.data),issued_at=self.now,expires_at=self.now+60000,claims={'bundle_id':'com.starryxhs.airsim','build':'200158','version':'2.0.0'})
    def envelope(self,value=None):
        raw=json.dumps(self.value if value is None else value,ensure_ascii=False,separators=(',',':')).encode()
        b64=lambda x:base64.urlsafe_b64encode(x).decode().rstrip('=')
        return json.dumps({'payload':b64(raw),'signature':b64(self.private.sign(DOMAIN+raw))}).encode()
    def check(self,raw,**options):
        return verify_approval(raw,self.public,options.get('purpose','ios-signing'),options.get('digest',self.digest),len(self.data),self.now)
    def test_approved_build_binds_source_identity_and_exact_bytes(self):
        value=self.check(self.envelope());self.assertEqual(value['source_revision'],'a'*40);self.assertEqual(value['claims']['build'],'200158')
    def test_missing_or_expired_approval_is_not_accepted(self):
        for raw in [b'{}',self.envelope({**self.value,'expires_at':self.now-1})]:
            with self.assertRaises(Exception):self.check(raw)
    def test_package_digest_and_approval_purpose_are_separate(self):
        with self.assertRaises(ValueError):self.check(self.envelope(),digest='0'*64)
        with self.assertRaises(ValueError):self.check(self.envelope(),purpose='release-catalog')
    def test_approval_uses_the_independently_pinned_key(self):
        other=Ed25519PrivateKey.generate().public_key().public_bytes(serialization.Encoding.PEM,serialization.PublicFormat.SubjectPublicKeyInfo)
        with self.assertRaises(Exception):verify_approval(self.envelope(),other,'ios-signing',self.digest,len(self.data),self.now)
    def test_local_signer_requires_approval_before_reading_any_signing_config(self):
        tool=runpy.run_path(str(Path(__file__).with_name('sign-local.py')))
        with self.assertRaisesRegex(ValueError,'independent build approval'):
            tool['sign'](Path('absent-source.ipa'),Path('absent-output.ipa'),Path('absent-config.json'))

if __name__=='__main__':unittest.main()
