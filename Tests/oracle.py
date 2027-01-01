"""Generate fixtures with Python's csv writer and verify the application's parser and writer independently."""
import csv, subprocess, sys, tempfile, itertools, io
from pathlib import Path
src=Path(__file__).resolve().parent.parent
b=src/'.build'
rows=[['ID','Название','Город','Цена','Примечание'],['0031','Андрей','Нижний Новгород','159,80','заказ с "кавычками"'],['0032','Ирина','Воронеж','14,70','холодный\nчай'],['0033','Евгений','Казань','8,20','срочно; можно завтра']]
en=[['Code','Company','City','Price','Note'],['001','René','München','159.80','déjà vu'],['002','Noël','Zürich','15.50','fiancé'],['003','Café','Lyon','1,50','français']]
errors=[]
with tempfile.TemporaryDirectory(dir=b) as root:
    saved={}
    for i,(enc,sep,q,line) in enumerate(itertools.product(['utf-8','utf-8-sig','utf-16','utf-16-be','utf-32','utf-32-be','cp1251','cp866','koi8-r','cp1252'],[',',';','|','\t','^'],['"',"'"],['\r\n','\n','\r'])):
        path=Path(root)/f'table-{i}.csv'
        data=[r[:] for r in (en if enc=='cp1252' else rows)]
        data[1][4]+=q+sep+q
        opts=dict(delimiter=sep,quotechar=q)
        with path.open('w',encoding=enc,newline='') as f:
            w=csv.writer(f,lineterminator=line,quoting=csv.QUOTE_ALL,**opts);w.writerows(data)
        saved[path]=(enc,opts,data)
    result=subprocess.run([b/'oracle',*saved],text=True,check=True,capture_output=True)
    for line in result.stdout.splitlines():
        p,*stats=line.split('\t')
        path=Path(p)
        enc,opts,data=saved[path]
        try:
            assert stats[0]!='ERROR'
            assert [int(i) for i in stats[:4]]==[len(data),len(data[0]),ord(opts['delimiter']),ord(opts['quotechar'])]
            assert path.read_bytes()==Path(p+'.same').read_bytes(), 'different bytes'
            with open(p+'.changed',encoding=enc,newline='') as f:actual=list(csv.reader(f,strict=True,**opts))
            data[-1][1]+='; "42"\r\nline'
            assert data==actual
        except Exception as e: errors.append((path.name,enc,opts,stats,repr(e)))
    assert len(result.stdout.splitlines())==len(saved)
    for issue in errors[:16]:print(issue)
    print('Independent csv + encoding checks:',len(saved)-len(errors),'/',len(saved))
    sys.exit(int(bool(errors)))
