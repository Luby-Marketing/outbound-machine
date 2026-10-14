import sys, hashlib, re, html as H, json
painel, modelo = sys.argv[1], sys.argv[2]
p = open(painel, 'rb').read().decode('utf-8')
m = open(modelo, 'rb').read().decode('utf-8').replace('\r\n', '\n').strip('\n')
r = {}
a = p.index('<pre id="dados" hidden translate="no">') + len('<pre id="dados" hidden translate="no">')
z = p.index('</pre>', a)
dados_esc = p[a:z]
t0 = p.index('<title>') + 7; t1 = p.index('</title>', t0)
reconstruido = (p[:t0] + '{{TITULO}}' + p[t1:a] + '{{DADOS}}' + p[z:]).rstrip('\n')
r['fora_dos_encaixes_igual_ao_modelo'] = reconstruido == m
dados = dados_esc.replace('&lt;', '<').replace('&amp;', '&')
meta, csv = dados.split('\n\n', 1)
r['md5_do_painel_recalculado'] = hashlib.md5(dados.encode('utf-8')).hexdigest()
r['md5_csv_embutido'] = hashlib.md5(csv.encode('utf-8')).hexdigest()
r['meta_chaves'] = [l.split(':')[0] for l in meta.split('\n')]
rec = [l for l in meta.split('\n') if l.startswith('recencia:')][0][len('recencia: '):].split(',')
r['recencia_n'] = len(rec); r['recencia_unicos'] = len(set(rec))
r['pessoas_meta'] = [l for l in meta.split('\n') if l.startswith('pessoas_na_lista')][0]
r['linhas_csv'] = len(csv.split('\n')) - 1
r['externos'] = re.findall(r'(?:src|href)\s*=\s*["\']?(?:https?:)?//', p)
r['tem_script_externo'] = bool(re.search(r'<script[^>]+src=', p))
r['tem_link_css'] = bool(re.search(r'<link[^>]+stylesheet', p))
print(json.dumps(r, ensure_ascii=False))
