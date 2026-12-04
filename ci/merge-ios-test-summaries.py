"""Combine original unit/UI xcresult summaries without hiding failures or skipped checks."""
from pathlib import Path
import copy,hashlib,json,sys
paths=[Path(p) for p in sys.argv[1:-1]]
assert len(paths)==2
values=[json.loads(p.read_text()) for p in paths]
devices=[c['device'] for v in values for c in v['devicesAndConfigurations']]
assert devices and all(d['deviceId']==devices[0]['deviceId'] and d['osVersion']==devices[0]['osVersion'] for d in devices)
result=copy.deepcopy(values[-1])
for key in ['passedTests','failedTests','skippedTests','expectedFailures','totalTestCount']:
    result[key]=sum(v.get(key,0) for v in values)
result['testFailures']=[f for v in values for f in v.get('testFailures',[])]
result['runtimeWarnings']=[w for v in values for w in v.get('runtimeWarnings',[])]
result['result']='Passed' if all(v['result']=='Passed' for v in values) else 'Failed'
result['title']='VOXORA unit and UI acceptance'
result['startTime']=min(v['startTime'] for v in values);result['finishTime']=max(v['finishTime'] for v in values)
configuration=copy.deepcopy(result['devicesAndConfigurations'][0])
for key in ['passedTests','failedTests','skippedTests','expectedFailures']:
    configuration[key]=sum(c.get(key,0) for v in values for c in v['devicesAndConfigurations'])
result['devicesAndConfigurations']=[configuration]
result['parts']=[{'path':str(p),'sha256':hashlib.sha256(p.read_bytes()).hexdigest(),
    'passedTests':v['passedTests'],'failedTests':v['failedTests'],'skippedTests':v['skippedTests']} for p,v in zip(paths,values)]
Path(sys.argv[-1]).write_text(json.dumps(result,indent=2))
