"""Exact TestFlight bundle/entitlement policy, separate from legacy distribution."""
from pathlib import Path, PurePosixPath
import fnmatch,hashlib,plistlib,stat,struct,zipfile,re

TEAM='HWUA93HFW5'
MAIN='com.voxora.ios'
TARGETS={MAIN:('testflight','VOXORA.entitlements',None),
 MAIN+'.widgets':('widgets','Widgets.entitlements','com.apple.widgetkit-extension'),
 MAIN+'.notifications':('notifications','Notifications.entitlements','com.apple.usernotifications.service')}

def require(ok,message):
 if not ok:raise ValueError(message)

def release_identity(value):
 require(isinstance(value,dict) and set(value)=={'bundle_id','build','version'},'Explicit release identity required')
 require(value['bundle_id']==MAIN and isinstance(value['build'],str) and re.fullmatch(r'[1-9][0-9]{0,11}',value['build'])
     and isinstance(value['version'],str) and re.fullmatch(r'(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)',value['version']),'Invalid release identity')
 return dict(value)

def inventory(archive,release,signed=False):
 release=release_identity(release)
 entries=archive.infolist();names=archive.namelist()
 require(len(entries)<20000 and len(set(names))==len(names) and sum(x.file_size for x in entries)<512*1024*1024,'Unsafe package size or duplicates')
 for entry in entries:
  path=PurePosixPath(entry.filename)
  require(not path.is_absolute() and '..' not in path.parts and '\\' not in entry.filename and not stat.S_ISLNK(entry.external_attr>>16),'Unsafe package path')
  require(not entry.filename.lower().endswith(('.p12','.p8','.pem','.key')),'Private material in package')
 mains=[n for n in names if n.startswith('Payload/') and n.count('/')==2 and n.endswith('.app/Info.plist')]
 require(len(mains)==1,'Expected one main app')
 main=mains[0].removesuffix('Info.plist'); infos=[mains[0]]+[n for n in names if n.endswith('.appex/Info.plist')]
 require(len(infos)==3,'Both TestFlight extensions are required')
 result={}
 for path in infos:
  info=plistlib.loads(archive.read(path));identifier=info.get('CFBundleIdentifier')
  require(identifier in TARGETS and identifier not in result,'Unexpected or duplicate bundle')
  if identifier!=MAIN:
   require(path.startswith(main+'PlugIns/') and path.count('/')==4,'Nested extension forbidden')
   require(info.get('NSExtension',{}).get('NSExtensionPointIdentifier')==TARGETS[identifier][2],'Wrong extension type')
  require(str(info.get('CFBundleVersion'))==release['build'] and info.get('CFBundleShortVersionString')==release['version'],'TestFlight version differs')
  require((path.removesuffix('Info.plist')+'embedded.mobileprovision' in names)==signed,'Unexpected provisioning mode')
  result[identifier]=(path.removesuffix('Info.plist'),info)
 require(result[MAIN][1].get('VoxoraDistribution')=='testflight','Not the isolated test build')
 return result

def requested_entitlements(config_directory,identifier):
 raw=(Path(config_directory)/TARGETS[identifier][1]).read_text()
 raw=raw.replace('$(AppIdentifierPrefix)',TEAM+'.').replace('$(PRODUCT_BUNDLE_IDENTIFIER)',identifier)
 result=plistlib.loads(raw.encode())
 result.update({'application-identifier':TEAM+'.'+identifier,'com.apple.developer.team-identifier':TEAM,'get-task-allow':False,'beta-reports-active':True})
 result.setdefault('keychain-access-groups',[TEAM+'.'+identifier])
 require(result['keychain-access-groups'][0]==TEAM+'.'+identifier,'Private keychain must remain first')
 require((TEAM+'.com.voxora.ios.shared' in result['keychain-access-groups'])==(identifier!=MAIN+'.widgets'),'Shared keychain scope differs')
 return result

def allowed_value(value,permission):
 if type(value) is bool:return type(permission) is bool and value==permission
 if permission=='*':return isinstance(value,str) or isinstance(value,list) and all(isinstance(v,str) for v in value)
 if isinstance(value,str):return isinstance(permission,str) and (permission==value or permission.endswith('*') and fnmatch.fnmatchcase(value,permission)) or isinstance(permission,list) and any(allowed_value(value,p) for p in permission)
 if isinstance(value,list):return isinstance(permission,list) and all(any(allowed_value(v,p) for p in permission) for v in value)
 return value==permission

def validate_profile(profile,identifier,certificate):
 require(profile.get('TeamIdentifier')==[TEAM] and profile['Entitlements'].get('application-identifier')==TEAM+'.'+identifier,'Wrong provisioning identity')
 require(not profile.get('ProvisionedDevices') and not profile.get('ProvisionsAllDevices') and profile['Entitlements'].get('beta-reports-active') is True and profile['Entitlements'].get('get-task-allow') is False,'Not an App Store distribution profile')
 require(certificate in profile['DeveloperCertificates'],'Wrong signing certificate')

def macho_entitlements(raw):
 # Device builds are thin arm64 Mach-O. Reject rather than guess other layouts.
 require(raw[:4]==b'\xcf\xfa\xed\xfe','Expected thin 64-bit Mach-O')
 ncmds=struct.unpack_from('<I',raw,16)[0];offset=32;signature=None
 for _ in range(ncmds):
  cmd,size=struct.unpack_from('<II',raw,offset)
  require(size>=8 and offset+size<=len(raw),'Invalid Mach-O command')
  if cmd==0x1d:signature=struct.unpack_from('<II',raw,offset+8)
  offset+=size
 require(signature is not None,'Missing code signature')
 start,length=signature;require(start+length<=len(raw),'Invalid signature bounds')
 magic,size,count=struct.unpack_from('>III',raw,start)
 require(magic==0xfade0cc0 and size<=length and count<32,'Invalid signature superblob')
 entitlements=None
 for i in range(count):
  kind,relative=struct.unpack_from('>II',raw,start+12+8*i)
  require(relative+8<=size,'Invalid signature slot')
  smagic,slength=struct.unpack_from('>II',raw,start+relative)
  require(slength>=8 and relative+slength<=size,'Invalid signature slot size')
  if kind==5:
   require(smagic==0xfade7171 and entitlements is None,'Invalid entitlement slot')
   entitlements=plistlib.loads(raw[start+relative+8:start+relative+slength])
 require(entitlements is not None,'Missing signed entitlements')
 return entitlements
