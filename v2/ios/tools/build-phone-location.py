"""Convert the supplied SQLite/CSV ZIP into a deterministic read-only phone prefix index."""
from pathlib import Path
import csv,hashlib,io,json,re,sqlite3,struct,sys,tempfile,zipfile
from contextlib import closing

source,target=map(Path,sys.argv[1:3])
with zipfile.ZipFile(source) as archive:
    assert set(archive.namelist())=={'phone-location-db-merged/'+n for n in ['phone.db','phone.csv','build_merged.py','query.py']}
    raw=archive.read('phone-location-db-merged/phone.db')
    with tempfile.TemporaryDirectory() as folder:
        database=Path(folder)/'phone.db';database.write_bytes(raw)
        with closing(sqlite3.connect(database.as_uri()+'?mode=ro&immutable=1',uri=True)) as connection:
            assert connection.execute('pragma integrity_check').fetchone()[0]=='ok'
            rows=connection.execute('select segment,province,city,zipcode,areacode,carrier,source from phone order by segment').fetchall()
    csv_rows=list(csv.reader(io.StringIO(archive.read('phone-location-db-merged/phone.csv').decode('utf-8-sig'))))
    assert csv_rows[0]==['segment','province','city','zipcode','areacode','carrier','source']
    assert csv_rows[1:]==[list(row) for row in rows], 'CSV and database disagree'
locations=sorted({(r[1],r[2],r[5]) for r in rows});assert len(locations)<65536
lookup={location:i for i,location in enumerate(locations)}
for row in rows:
    assert re.fullmatch(r'1[3-9][0-9]{5}',row[0])
    assert all(isinstance(v,str) and len(v)<=80 and not any(ord(ch)<32 for ch in v) for v in row)
dictionary=json.dumps([dict(province=p,city=c,carrier=o) for p,c,o in locations],ensure_ascii=False,separators=(',',':')).encode()
index=b''.join(struct.pack('<IH',int(r[0]),lookup[(r[1],r[2],r[5])]) for r in rows)
data=b'ASPHDB01'+struct.pack('<II',len(rows),len(dictionary))+dictionary+index
# Verify every converted prefix against the original source, not only samples.
for i,row in enumerate(rows):
    prefix,location=struct.unpack_from('<IH',data,16+len(dictionary)+i*6)
    assert str(prefix)==row[0] and locations[location]==(row[1],row[2],row[5])
target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(data)
metadata={'format':'ASPHDB01','prefix_count':len(rows),'location_count':len(locations),'bytes':len(data),
 'source_zip_sha256':hashlib.sha256(source.read_bytes()).hexdigest(),'source_db_sha256':hashlib.sha256(raw).hexdigest(),
 'index_sha256':hashlib.sha256(data).hexdigest(),'csv_database_all_rows_equal':True,'all_converted_records_verified':True,
 'description':'User supplied merged prefix database; original segment carrier, not live location or ported carrier.'}
target.with_suffix('.json').write_text(json.dumps(metadata,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
print(json.dumps(metadata))
