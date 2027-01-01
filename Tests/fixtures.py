"""Generate deterministic decimal MB fixtures. The final row contains the only unique marker."""
import os, sys
from pathlib import Path
out=Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
cities=['Казань','Екатеринбург','Ижевск','Тула','Нижний Новгород','Владивосток','Красноярск','Москва','Сочи','Самара','Псков']
header='ID;Город;Товар;Дата;Цена;Количество;Статус;Описание\r\n'.encode()
for mb in [30,50,100]:
    target = mb*1000*1000
    file=out/('orders-%d.csv'%mb)
    n=0
    with file.open('wb',buffering=2**20) as f:
        f.write(header)
        while f.tell()<target-350:
            n+=1
            comment=['доставка','"акция; склад"','"полка ""А"""','"оплата\r\nпри получении"','обычный',''][n%6]
            row=f'{n:08d};{cities[n%len(cities)]};SKU-{(n*4271)%100000:05d};2026-{1+n%12:02d}-{1+n%27:02d};{n%9000+100},{(n*13)%100:02d};{n%5+1};{"В пути" if n%4 else "Выдан"};{comment}\r\n'
            f.write(row.encode())
        n+=1
        tail=f'{n:08d};Пермь;SKU-22222;2026-12-31;149,99;1;Выдан;проверка-'.encode()+b'NEEDLE-END'
        f.write(tail + b' '*(target-f.tell()-len(tail)-2)+b'\r\n')
    assert file.stat().st_size==target
    print(mb, n, 'data records + header', flush=True)

if '--extended' in sys.argv[2:]:
    source = (out / 'orders-100.csv').read_bytes().decode('utf-8')
    for enc in ['cp1251', 'utf-16', 'utf-8-sig']:
        block = source.encode(enc)
        if enc == 'cp1251':
            block += block
        line = b'\r\x00\n\x00' if enc == 'utf-16' else b'\r\n'
        end = block.rfind(line, 0, 100000000) + len(line)
        (out / (enc + '.csv')).write_bytes(block[:end])
    for name, row in [
        ('short', b'1,2\n'),
        ('dense', b'1,2,3,4,5,6,7,8,9,0\n'),
        ('wide', b','.join([b'cell'] * 2000) + b'\n'),
        ('single', b'a'*1000000 + b';value\n'),
    ]:
        (out / (name + '.csv')).write_bytes(row * (100000000 // len(row)))
