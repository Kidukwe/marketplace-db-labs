"""Export measured lab06 results through psql; connection uses PG* / .pgpass."""
import argparse
import csv
import datetime
import json
from pathlib import Path
import statistics
import subprocess


def query(sql):
    result = subprocess.run(
        ['psql', '-X', '-A', '-t', '-v', 'ON_ERROR_STOP=1', '-c', sql],
        check=True, capture_output=True, text=True,
    )
    return json.loads(result.stdout)


def scans(node):
    found = []
    if 'Scan' in node['Node Type']:
        found.append((node['Node Type'] + ' ' + node.get('Index Name', '')).strip())
    for child in node.get('Plans', []):
        found.extend(scans(child))
    return found


def write_csv(path, rows):
    with path.open('w', newline='', encoding='utf-8') as stream:
        writer = csv.DictWriter(stream, fieldnames=rows[0].keys(), lineterminator='\n')
        writer.writeheader()
        writer.writerows(rows)


def export(out):
    subprocess.run(['psql', '-X', '-v', 'ON_ERROR_STOP=1', '-f',
                    str(Path(__file__).with_name('verify.sql'))], check=True)
    plans = query("""SELECT json_agg(json_build_object(
        'phase',phase,'query',query_name,'run',run,'result_hash',result_hash,
        'explain',plan) ORDER BY phase,query_name,run) FROM lab06.plans""")
    times = query("""SELECT json_agg(t ORDER BY variant,run)
        FROM (SELECT * FROM lab06.insert_times) t""")
    summary = []
    for name in sorted({p['query'] for p in plans}):
        for phase in ['before', 'btree', 'gin']:
            group = [p for p in plans if p['query'] == name and p['phase'] == phase]
            summary.append(dict(query=name, phase=phase,
                median_ms=round(statistics.median(p['explain'][0]['Execution Time'] for p in group), 3),
                scans='; '.join(scans(group[0]['explain'][0]['Plan'])),
                rows=group[0]['explain'][0]['Plan']['Actual Rows']))
    meta = query("""SELECT json_build_object('version',version(),
        'rows',(SELECT count(*) FROM lab06.products),
        'public_products',(SELECT count(*) FROM public.products),
        'settings',(SELECT json_agg(json_build_array(name,setting,unit) ORDER BY name)
          FROM pg_settings WHERE name IN ('shared_buffers','work_mem','random_page_cost',
              'seq_page_cost','jit','enable_seqscan')),
        'index_sizes',(SELECT json_agg(json_build_array(indexname,
          pg_relation_size(format('%I.%I',schemaname,indexname)::regclass)) ORDER BY indexname)
          FROM pg_indexes WHERE schemaname='lab06' AND tablename='products'))""")
    meta.update(date=datetime.date.today().isoformat(), repetitions=5, warmup=1,
                verification='verify.sql passed; results match across phases',
                insert_medians={v: round(statistics.median(float(t['elapsed_ms'])
                    for t in times if t['variant'] == v), 3) for v in ['plain', 'indexed']})
    out.mkdir(parents=True, exist_ok=True)
    for filename, data in [('plans.json', plans), ('environment.json', meta)]:
        (out / filename).write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n')
    write_csv(out / 'select_summary.csv', summary)
    write_csv(out / 'insert_times.csv', times)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out', type=Path, default=Path(__file__).with_name('results'))
    export(parser.parse_args().out)
