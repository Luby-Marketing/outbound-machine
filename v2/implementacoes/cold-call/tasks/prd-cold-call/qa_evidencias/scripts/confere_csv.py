import sys, hashlib, re, json
caminho = sys.argv[1]
b = open(caminho, 'rb').read()
r = {'bom': b.startswith(b'\xef\xbb\xbf'), 'crlf': b.count(b'\r\n'), 'termina_lf': b.endswith(b'\n')}
t = (b[3:] if r['bom'] else b).replace(b'\r\n', b'\n').rstrip(b'\n')
r['md5'] = hashlib.md5(t).hexdigest()
s = t.decode('utf-8')
linhas = s.split('\n')
CAB = 'status;primeira_entrega;subiu_de_faixa;faixa_anterior;faixa;pts_30d;pts_14d;pts_7d;nome;empresa;cargo;telefone;linkedin;email;mercado;pais;motivo;ultimo_sinal;atencao;site_empresa;linkedin_empresa;setor_empresa;funcionarios_empresa'
# as faixas de funcionarios que a consulta escreve (tarefa 7.0): com "a", nunca hifen
FAIXAS_FUNC = ['1 a 10', '11 a 50', '51 a 200', '201 a 500', '501 a 1.000', '1.001 a 5.000', '5.001 a 10.000', 'mais de 10.000']
N = len(CAB.split(';'))
r['cabecalho_ok'] = linhas[0] == CAB
def campos(l):
    out, v, q, i = [], '', False, 0
    while i < len(l):
        c = l[i]
        if q:
            if c != '"': v += c
            elif i+1 < len(l) and l[i+1] == '"': v += '"'; i += 1
            else: q = False
        elif c == '"' and v == '': q = True
        elif c == ';': out.append(v); v = ''
        else: v += c
        i += 1
    out.append(v); return out
P = [campos(l) for l in linhas[1:]]
r['pessoas'] = len(P)
r['campos_errados'] = sum(1 for p in P if len(p) != N)
fx = {'ligar urgente': 5, 'ligar': 4, 'aquecer': 3, 'cadência': 0}
def faixa_de(p): return 'ligar urgente' if p >= 5 else 'ligar' if p == 4 else 'aquecer' if p == 3 else 'cadência'
viol = {'faixa_incoerente':0,'janelas_fora_de_ordem':0,'ordem_pts':0,'tel_apostrofo':0,'tel_vazio_count':0,'data_formato':0,'status_invalido':0,'mercado_invalido':0,'site_nao_dominio':0,'linkedin_emp_fora':0,'linkedin_pessoa_fora':0,'formula':0,'novo_com_data':0,'funcionarios_fora_das_faixas':0,'funcionarios_com_hifen':0,'setor_com_espaco_nas_pontas':0}
cont = {'faixa':{}, 'mercado':{}, 'status':{}, 'com_tel':0, 'com_atencao':0, 'site':0, 'li_emp':0, 'li_pessoa':0, 'cargo':0, 'pais':0, 'li_emp_http':0, 'li_pessoa_http':0, 'pts14_branco':0, 'pts7_branco':0, 'setor':0, 'funcionarios':0, 'so_um_de_setor_funcionarios':0, 'faixa_funcionarios':{}}
ant = None
dom = re.compile(r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$')
for p in P:
    if len(p) != N: continue
    st, pe, sub, fa, f, p30, p14, p7, nome, emp, cargo, tel, li, em, mk, pais, mot, ult, at, site, lie, setor, func = p
    cont['faixa'][f] = cont['faixa'].get(f,0)+1; cont['mercado'][mk] = cont['mercado'].get(mk,0)+1; cont['status'][st] = cont['status'].get(st,0)+1
    if st not in ('novo','antigo'): viol['status_invalido'] += 1
    if st == 'novo' and (pe or fa): viol['novo_com_data'] += 1
    if mk not in ('BR','US'): viol['mercado_invalido'] += 1
    if faixa_de(int(p30)) != f: viol['faixa_incoerente'] += 1
    a, b2 = (int(p7) if p7 else None), (int(p14) if p14 else None)
    if (a is not None and (b2 is None or a > b2)) or (b2 is not None and b2 > int(p30)): viol['janelas_fora_de_ordem'] += 1
    if ant is not None and int(p30) > ant: viol['ordem_pts'] += 1
    ant = int(p30)
    if p14 == '': cont['pts14_branco'] += 1
    if p7 == '': cont['pts7_branco'] += 1
    if tel: cont['com_tel'] += 1
    if tel.startswith("'"): viol['tel_apostrofo'] += 1
    for d in (pe, ult):
        if d and not re.fullmatch(r'\d\d/\d\d/\d{4}', d): viol['data_formato'] += 1
    if at: cont['com_atencao'] += 1
    if cargo: cont['cargo'] += 1
    if pais: cont['pais'] += 1
    if site:
        cont['site'] += 1
        if not dom.match(site): viol['site_nao_dominio'] += 1
    if lie:
        cont['li_emp'] += 1
        if lie.startswith('http://'): cont['li_emp_http'] += 1
        if not re.match(r'^https?://(www\.)?linkedin\.com/', lie): viol['linkedin_emp_fora'] += 1
    if li:
        cont['li_pessoa'] += 1
        if li.startswith('http://'): cont['li_pessoa_http'] += 1
        if not re.match(r'^https?://([a-z]+\.)?linkedin\.com/', li): viol['linkedin_pessoa_fora'] += 1
    if setor:
        cont['setor'] += 1
        if setor != setor.strip(): viol['setor_com_espaco_nas_pontas'] += 1
    if func:
        cont['funcionarios'] += 1
        if func not in FAIXAS_FUNC: viol['funcionarios_fora_das_faixas'] += 1
        if '-' in func: viol['funcionarios_com_hifen'] += 1
    cont['faixa_funcionarios'][func or '(vazio)'] = cont['faixa_funcionarios'].get(func or '(vazio)', 0) + 1
    if bool(setor) != bool(func): cont['so_um_de_setor_funcionarios'] += 1
    for k, v in enumerate(p):
        if re.match(r'^[=+@-]', v) and not (k == 11 and re.match(r'^\+[0-9(][0-9 ().-]*$', v)): viol['formula'] += 1
r['violacoes'] = viol; r['contagens'] = cont
print(json.dumps(r, ensure_ascii=False))
