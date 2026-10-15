"""Testes da tarefa 3.0 — conjuntos FICTÍCIOS para o painel de ligação.

Gera planilhas no contrato da skill (23 colunas desde a tarefa 7.0, 14/10/2026; as mesmas regras de aspas e de proteção
de fórmula da consulta), monta os painéis com as receitas do §5 **como estão escritas** em
receitas-cold-call.md (Python e PowerShell) e grava em ./saida o que a página de testes (testes.html) abre,
inclusive planilhas fora do contrato, que o painel tem de recusar.

Uso:  python gera_ficticio.py [pasta da skill lista-cold-call]
Nenhum dado real entra aqui: nomes, empresas, e-mails e telefones são inventados.
"""
import datetime as dt
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

AQUI = Path(__file__).resolve().parent
SAIDA = AQUI / 'saida'
SKILL = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(
    'C:/dev/Tasks/outbound_machine/plugins/outbound-campaigns/skills/lista-cold-call')
MODELO = SKILL / 'references' / 'painel-template.html'
RECEITAS = SKILL / 'references' / 'receitas-cold-call.md'

COLUNAS = ['status', 'primeira_entrega', 'subiu_de_faixa', 'faixa_anterior', 'faixa', 'pts_30d', 'pts_14d',
           'pts_7d', 'nome', 'empresa', 'cargo', 'telefone', 'linkedin', 'email', 'mercado', 'pais', 'motivo',
           'ultimo_sinal', 'atencao', 'site_empresa', 'linkedin_empresa', 'setor_empresa', 'funcionarios_empresa']
FAIXAS = ['ligar urgente', 'ligar', 'aquecer', 'cadência']
# as faixas de funcionários que a consulta do §1 escreve (com "a", nunca hífen)
FAIXAS_FUNCIONARIOS = ['1 a 10', '11 a 50', '51 a 200', '201 a 500', '501 a 1.000', '1.001 a 5.000', '5.001 a 10.000',
                       'mais de 10.000']
SETORES = ['information technology & services', 'computer software', 'financial services', 'hospital & health care',
           'retail', 'staffing & recruiting']
AGORA = dt.datetime(2026, 10, 13, 17, 0)
NOME_LONGO = 'Maria Fernanda de Albuquerque Cavalcanti Montenegro e Vasconcelos Neta (Fictícia)'
EMPRESA_LONGA = 'EmpresaFicticiaComUmNomeMuitoLongoESemNenhumEspacoParaQuebrarALinhaNoMeioDaTelaDoCelular'


# Site e LinkedIn da empresa (colunas 20 e 21): o valor que a planilha traz e o endereço que o painel tem de
# montar. Escrito à mão, caso a caso, para não repetir a conferência do modelo: '' = não vira link, aparece
# como texto. Os domínios terminam em .example (reservado para exemplos): nada aqui aponta para empresa real.
CASOS_SITE = {
    8: ('javascript:alert(1)', ''),
    10: ('acme.example/<script>window.__xss_site=1</script>', ''),
    12: ('"><img src=x onerror="window.__xss_img=1">', ''),
    14: ('Empresa-Exemplo-Maiuscula.EXAMPLE', 'https://empresa-exemplo-maiuscula.example/'),
    15: ('loja.br.empresa-exemplo-15.example', 'https://loja.br.empresa-exemplo-15.example/'),
    16: ('https://empresa-exemplo-16.example', ''),
    18: ('empresa exemplo.example', ''),
    20: ('contato@empresa-exemplo-20.example', ''),
    22: ('empresa-exemplo-22.example:8080', ''),
    24: ('empresa-exemplo-24.example/sobre', ''),
    26: ('intranet', ''),
    28: ('192.0.2.10', ''),
    29: ('-empresa-exemplo-29.example', ''),
    30: ('empresa-exemplo-30.example.', ''),
    32: ('empresa_exemplo.example', ''),
    34: ('https://' + 'x' * 110 + '.example/um-caminho-muito-longo-e-sem-espaco-para-quebrar-a-linha', ''),
    36: ('empresa-sem-nome-36.example', 'https://empresa-sem-nome-36.example/'),
    37: ('empresa-exemplo-37.example?x=1', ''),
    38: ('exemplo..example', ''),
    39: ('ftp://empresa-exemplo-39.example', ''),
}
# Setor e funcionários da empresa (colunas 22 e 23, tarefa 7.0): o painel mostra sempre como TEXTO, nunca link nem
# HTML. Os casos difíceis abaixo têm de aparecer exatamente como estão (sem o apóstrofo de proteção da planilha).
CASOS_SETOR = {
    3: '=HYPERLINK("https://exemplo.example","clique")',
    5: '<script>window.__xss_setor=1</script>',
    7: 'https://setor-exemplo.example',
    9: 'banking; finance "global"',
    11: 'SetorFicticioComUmNomeMuitoLongoESemNenhumEspacoParaQuebrarALinhaNoCelular',
    13: '<img src=x onerror="window.__xss_setor_img=1">',
}
CASOS_FUNCIONARIOS = {
    5: '<b>51 a 200</b>',
    7: 'javascript:alert(1)',
}
CASOS_LINKEDIN_EMPRESA = {
    8: ('javascript:alert(1)', ''),
    10: ('https://exemplo.example/company/empresa-exemplo-10', ''),
    12: ('http://www.linkedin.com/company/x', 'https://www.linkedin.com/company/x'),
    14: ('https://www.linkedin.com/company/empresa-exemplo-14', 'https://www.linkedin.com/company/empresa-exemplo-14'),
    15: ('https://br.linkedin.com/company/empresa-exemplo-15', ''),
    16: ('https://www.linkedin.com.exemplo.example/company/empresa-exemplo-16', ''),
    18: ('https://www.linkedin.com@exemplo.example/company/empresa-exemplo-18', ''),
    20: ('https://exemplo.example@www.linkedin.com/company/empresa-exemplo-20', ''),
    22: ('www.linkedin.com/company/empresa-exemplo-22', ''),
    24: ('https://www.linkedin.com:8443/company/empresa-exemplo-24', ''),
    26: ('https://linkedin.com/company/empresa-exemplo-26', 'https://linkedin.com/company/empresa-exemplo-26'),
    28: ('https://www.linkedin.com/company/empresa exemplo', ''),
    29: ('"><img src=x onerror="window.__xss_img2=1">', ''),
    30: ('data:text/html,<script>window.__xss_data=1</script>', ''),
    32: ('HTTPS://WWW.LINKEDIN.COM/company/empresa-exemplo-32', 'https://www.linkedin.com/company/empresa-exemplo-32'),
    34: ('https://exemplo.example/' + 'y' * 120, ''),
    35: ('https://falsolinkedin.com/company/empresa-exemplo-35', ''),
    36: ('https://www.linkedin.com/company/empresa-sem-nome-36', 'https://www.linkedin.com/company/empresa-sem-nome-36'),
    37: ('//www.linkedin.com/company/empresa-exemplo-37', ''),
    38: ('https://www.linkedin.com\\@exemplo.example/', ''),
    39: ('ftp://www.linkedin.com/company/empresa-exemplo-39', ''),
    40: ('http://linkedin.com/company/empresa-exemplo-40', 'https://linkedin.com/company/empresa-exemplo-40'),
    42: ('http://www.linkedin.com:443/company/empresa-exemplo-42', ''),
}


def faixa_de(pts):
    return FAIXAS[0] if pts >= 5 else FAIXAS[1] if pts == 4 else FAIXAS[2] if pts == 3 else FAIXAS[3]


def pessoa(i):
    pts30 = 6 if i <= 2 else 5 if i <= 4 else 4 if i <= 20 else 3 if i <= 40 else i % 3
    pts14 = '' if i % 4 == 0 else min(pts30, i % 5)
    pts7 = '' if (pts14 == '' or i % 2 == 0) else min(pts14, i % 3)
    mercado = 'BR' if i % 3 == 0 else 'US'
    antigo = i % 5 == 0
    faixa = faixa_de(pts30)
    subiu = antigo and i % 10 == 0 and faixa != FAIXAS[3]
    sinal = AGORA - dt.timedelta(minutes=(i * 2377) % 41000)
    tem_tel = i % 4 in (1, 2)
    tel = ('+55 11 0000-%04d' % i if mercado == 'BR' else '+1 415-555-01%02d' % (i % 100)) if tem_tel else ''
    # site: em branco, domínio, domínio com www; LinkedIn da empresa: em branco, http://www (o formato do export do
    # Apollo, que é o da fila real), https://www, e https sem www com barra no fim. O link sai sempre em https.
    emp = 1 + i % 17
    site = '' if i % 5 == 4 else ('www.' if i % 5 == 3 else '') + 'empresa-exemplo-%d.example' % emp
    li_emp = ('' if i % 6 == 5 else 'https://linkedin.com/company/empresa-exemplo-%d/' % emp if i % 6 == 4
              else ('http' if i % 6 in (0, 1) else 'https') + '://www.linkedin.com/company/empresa-exemplo-%d' % emp)
    p = {
        'pk': 'ficticio-%03d' % i,
        'status': 'antigo' if antigo else 'novo',
        'primeira_entrega': '%02d/09/2026' % (1 + i % 28) if antigo else '',
        'subiu_de_faixa': 'sim' if subiu else 'não',
        'faixa_anterior': (FAIXAS[FAIXAS.index(faixa) + 1] if subiu else faixa) if antigo else '',
        'faixa': faixa,
        'pts_30d': str(pts30), 'pts_14d': str(pts14), 'pts_7d': str(pts7),
        'nome': 'Pessoa Fictícia %03d' % i,
        'empresa': 'Empresa Exemplo %d' % (1 + i % 17),
        'cargo': ['CTO', 'VP of Engineering', 'Head de Tecnologia', 'Diretora de Produto'][i % 4],
        'telefone': tel,
        # metade em http:// (o formato do export do Apollo, que é o da fila real); o link sai sempre em https
        'linkedin': '' if i % 7 == 0 else ('http' if i % 2 == 0 else 'https') + '://www.linkedin.com/in/pessoa-ficticia-%03d' % i,
        '_linkedin': '' if i % 7 == 0 else 'https://www.linkedin.com/in/pessoa-ficticia-%03d' % i,
        'email': 'pessoa%03d@empresa-exemplo.example' % i,
        'mercado': mercado,
        'pais': '' if i % 6 == 0 else ('Brazil' if mercado == 'BR' else 'United States'),
        'motivo': 'abriu %d× em %d dias, %d e-mails' % (2 + i % 4, 1 + i % 3, 1 + i % 2) + (' · clicou' if i % 9 == 0 else ''),
        'ultimo_sinal': sinal.strftime('%d/%m/%Y'),
        'atencao': '',
        'site_empresa': site,
        'linkedin_empresa': li_emp,
        '_site': 'https://' + site + '/' if site else '',
        '_linkedin_empresa': 'https://' + li_emp[len('http://'):] if li_emp.startswith('http://') else li_emp,
        # setor e funcionários: em branco às vezes, independentes um do outro
        'setor_empresa': '' if i % 7 == 2 else SETORES[i % len(SETORES)],
        'funcionarios_empresa': '' if i % 9 == 4 else FAIXAS_FUNCIONARIOS[i % len(FAIXAS_FUNCIONARIOS)],
        '_sinal': sinal,
    }
    especiais = {
        1: {'nome': 'Ana "Nina" Exemplo'},
        2: {'empresa': 'Acme; Filial Fictícia'},
        3: {'cargo': '-Head of Engineering'},
        5: {'telefone': '+55 11 0000-0005 ramal 3'},
        6: {'telefone': '(11) 0000-0006'},
        7: {'cargo': '<b>CTO</b> & Co'},
        9: {'empresa': '</pre><script>window.__xss=1</script>'},
        11: {'nome': NOME_LONGO},
        13: {'empresa': EMPRESA_LONGA},
        17: {'linkedin': 'javascript:alert(1)', '_linkedin': ''},
        19: {'linkedin': 'linkedin.com/in/sem-esquema-019', '_linkedin': 'https://linkedin.com/in/sem-esquema-019'},
        21: {'atencao': 'reunião marcada (10/10/2026)'},
        23: {'linkedin': 'perfil não informado', '_linkedin': ''},
        25: {'atencao': 'empresa na lista de bloqueio: Empresa Exemplo 9 · cliente · domínio do e-mail | negócio aberto no HubSpot'},
        27: {'atencao': 'mercado a confirmar (campanhas do Brasil e dos EUA)'},
        31: {'nome': ''},
        33: {'linkedin': 'https://exemplo.example/perfil-033', '_linkedin': ''},
        36: {'empresa': ''},
        # LinkedIn da pessoa: a mesma regra do da empresa, mais o endereço sem esquema
        41: {'linkedin': 'http://www.linkedin.com/in/pessoa-ficticia-041', '_linkedin': 'https://www.linkedin.com/in/pessoa-ficticia-041'},
        43: {'linkedin': 'https://user:pass@www.linkedin.com/in/pessoa-ficticia-043', '_linkedin': ''},
        44: {'linkedin': 'https://br.linkedin.com/in/pessoa-ficticia-044', '_linkedin': ''},
        45: {'linkedin': 'www.linkedin.com/in/sem-esquema-045', '_linkedin': 'https://www.linkedin.com/in/sem-esquema-045'},
        46: {'linkedin': 'http://www.linkedin.com:8080/in/pessoa-ficticia-046', '_linkedin': ''},
        47: {'linkedin': 'HTTP://WWW.LINKEDIN.COM/in/pessoa-ficticia-047', '_linkedin': 'https://www.linkedin.com/in/pessoa-ficticia-047'},
        48: {'linkedin': 'br.linkedin.com/in/sem-esquema-048', '_linkedin': ''},
        49: {'linkedin': 'http://user@linkedin.com/in/pessoa-ficticia-049', '_linkedin': ''},
    }
    p.update(especiais.get(i, {}))
    if i in CASOS_SITE:
        p['site_empresa'], p['_site'] = CASOS_SITE[i]
    if i in CASOS_LINKEDIN_EMPRESA:
        p['linkedin_empresa'], p['_linkedin_empresa'] = CASOS_LINKEDIN_EMPRESA[i]
    if i in CASOS_SETOR:
        p['setor_empresa'] = CASOS_SETOR[i]
    if i in CASOS_FUNCIONARIOS:
        p['funcionarios_empresa'] = CASOS_FUNCIONARIOS[i]
    return p


def sobre_empresa(p):
    """O texto que o painel mostra com setor e funcionários; '' = a linha não aparece."""
    return ' · '.join(x for x in (('Setor: ' + p['setor_empresa']) if p['setor_empresa'] else '',
                                  (p['funcionarios_empresa'] + ' funcionários') if p['funcionarios_empresa'] else '') if x)


def links_empresa(p):
    """O que o painel tem de mostrar ao lado da empresa: link (texto visível, endereço, nome acessível) ou texto."""
    quem = p['empresa'] or 'de ' + (p['nome'] or 'Sem nome')
    out = []
    for valor, href, visivel, de_quem in ((p['site_empresa'], p['_site'], 'Site', ' da empresa ' + quem),
                                          (p['linkedin_empresa'], p['_linkedin_empresa'], 'LinkedIn da empresa', ' ' + quem)):
        if valor:
            out.append('link|%s|%s|%s%s (abre em nova aba)' % (visivel, href, visivel, de_quem) if href
                       else 'texto|%s: %s' % (visivel, valor))
    return out


def ordenar(pessoas):
    """A ordem da entrega (TechSpec): pontos, novos, quem subiu, sinal mais recente."""
    return sorted(pessoas, key=lambda p: (-int(p['pts_30d']), p['status'] != 'novo', p['subiu_de_faixa'] != 'sim',
                                          -p['_sinal'].timestamp(), p['pk']))


def campo(i, valor):
    """Um campo como a consulta do §1 o escreve: sem quebra de linha, com proteção de fórmula e aspas."""
    b = re.sub(r'[\r\n\t]+', ' ', valor or '').strip()
    if re.match(r'^[=+@-]', b) and not (i == 12 and re.match(r'^\+[0-9(][0-9 ().-]*$', b)):
        b = "'" + b
    if '"' in b or ';' in b:
        b = '"' + b.replace('"', '""') + '"'
    return b


def conjunto(nome, pessoas, mercado, colunas=COLUNAS, cabecalho=None, estraga=None):
    """colunas/cabecalho/estraga só mudam nas planilhas fora do contrato, que o painel tem de recusar."""
    pessoas = ordenar(pessoas)
    for n, p in enumerate(pessoas, 1):
        p['n'] = n
    linhas = [';'.join(campo(i, p.get(c, '')) for i, c in enumerate(colunas, 1)) for p in pessoas]
    csv = '\n'.join([';'.join(cabecalho or colunas)] + (estraga(linhas) if estraga else linhas))
    recentes = sorted(pessoas, key=lambda p: (-p['_sinal'].timestamp(), p['n']))
    top = recentes[:50]
    rotulo = {'br': 'Brasil', 'us': 'EUA', 'todos': 'Brasil e EUA'}[mercado]
    meta = '\n'.join([
        'titulo: Lista de ligação %s %s (fictícia)' % (rotulo, AGORA.strftime('%d/%m/%Y')),
        'mercado: ' + mercado,
        'gerado_em: %s (horário de Brasília)' % AGORA.strftime('%d/%m/%Y %H:%M'),
        'pessoas_na_lista: %d' % len(pessoas),
        'recencia:' + (' ' + ','.join(str(p['n']) for p in recentes) if recentes else ''),
    ])

    def visivel(p):
        return p['nome'] or 'Sem nome'

    filtros = []
    for m in ('', 'BR', 'US'):
        for novos in (False, True):
            for tel in (False, True):
                ok = [p for p in pessoas if (not m or p['mercado'] == m)
                      and (not novos or p['status'] == 'novo' or p['subiu_de_faixa'] == 'sim')
                      and (not tel or p['telefone'])]
                filtros.append({'mercado': m, 'novos': novos, 'tel': tel, 'n': len(ok),
                                'primeiro': visivel(ok[0]) if ok else None,
                                'top': [visivel(p) for p in recentes if p in ok][:50]})
    esperado = {
        'n': len(pessoas),
        'ordem': [visivel(p) for p in pessoas],
        'top': [visivel(p) for p in top],
        'faixas': {f: sum(p['faixa'] == f for p in pessoas) for f in FAIXAS},
        'com_tel': sum(bool(p['telefone']) for p in pessoas),
        'novas': sum(p['status'] == 'novo' for p in pessoas),
        'antigas': sum(p['status'] == 'antigo' for p in pessoas),
        'subiram': sum(p['subiu_de_faixa'] == 'sim' for p in pessoas),
        'com_atencao': sum(bool(p['atencao']) for p in pessoas),
        'com_link': sum(bool(p['linkedin'] and p['_linkedin']) for p in pessoas),
        'com_link_site': sum(bool(p['site_empresa'] and p['_site']) for p in pessoas),
        'com_link_linkedin_empresa': sum(bool(p['linkedin_empresa'] and p['_linkedin_empresa']) for p in pessoas),
        'sem_nada_da_empresa': sum(not p['site_empresa'] and not p['linkedin_empresa'] for p in pessoas),
        'com_sobre_empresa': sum(bool(sobre_empresa(p)) for p in pessoas),
        'filtros': filtros,
        'pessoas': {p['pk']: {c: p[c] for c in COLUNAS} | {'n': p['n'], 'links_empresa': links_empresa(p),
                                                          'sobre_empresa': sobre_empresa(p),
                                                          'linkedin_href': p['_linkedin'] if p['linkedin'] else ''} for p in pessoas},
    }
    return {'nome': nome, 'csv': csv, 'meta': meta, 'md5': hashlib.md5((meta + '\n\n' + csv).encode('utf-8')).hexdigest(),
            'esperado': esperado}


def receita(linguagem):
    texto = RECEITAS.read_text(encoding='utf-8').replace('\r\n', '\n')
    secao = texto.split('## §5 Montar o painel', 1)[1]
    return re.search(r'```%s\n(.*?)```' % linguagem, secao, re.S).group(1)


def montar_python(script, c, saida, md5=None, modelo=MODELO):
    r = subprocess.run([sys.executable, str(script), str(modelo), str(c['_csv']), str(c['_meta']), md5 or c['md5'],
                        str(saida)], capture_output=True, text=True, encoding='utf-8')
    return r.stdout.strip() + r.stderr.strip()


def montar_powershell(corpo, pasta, c, saida, md5=None, modelo=MODELO):
    linhas = corpo.split('\n')
    i = [k for k, l in enumerate(linhas) if l.startswith('$modelo = ')]
    j = [k for k, l in enumerate(linhas) if l.startswith('$esperado = ')]
    assert len(i) == 1 and len(j) == 1 and j[0] == i[0] + 1, 'receita PowerShell mudou de forma'
    linhas[i[0]] = "$modelo = '%s'; $csv = '%s'; $meta = '%s'" % (modelo, c['_csv'], c['_meta'])
    linhas[j[0]] = "$esperado = '%s'; $saida = '%s'" % (md5 or c['md5'], saida)
    ps1 = pasta / 'monta.ps1'
    ps1.write_text('\n'.join(linhas), encoding='utf-8-sig')
    r = subprocess.run(['powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', str(ps1)],
                       capture_output=True, text=True, encoding='utf-8', errors='replace')
    return r.stdout.strip() + r.stderr.strip()


def main():
    SAIDA.mkdir(parents=True, exist_ok=True)
    for velho in SAIDA.iterdir():   # a pasta fica: o servidor de testes pode estar com ela aberta
        velho.unlink()
    todos = [pessoa(i) for i in range(1, 121)]
    conjuntos = [
        conjunto('cheio', [pessoa(i) for i in range(1, 121)], 'todos'),
        conjunto('us', [p for p in (pessoa(i) for i in range(1, 121)) if p['mercado'] == 'US'], 'us'),
        conjunto('pequeno', [pessoa(i) for i in range(1, 8)], 'todos'),
        conjunto('vazio', [], 'br'),
    ]
    assert len(todos) == 120
    # planilhas fora do contrato: a montagem grava (ela só confere a impressão digital), quem recusa é a página
    renomeada = COLUNAS[:21] + ['setor', 'funcionarios_empresa']
    recusados = {
        'cab-19': ('cabeçalho de 19 colunas (planilha de antes das colunas da empresa)', dict(colunas=COLUNAS[:19])),
        'cab-21': ('cabeçalho de 21 colunas (planilha de antes do setor e dos funcionários)', dict(colunas=COLUNAS[:21])),
        'cab-trocada': ('as duas colunas novas em ordem trocada', dict(colunas=COLUNAS[:21] + ['funcionarios_empresa', 'setor_empresa'])),
        'cab-faltando': ('sem a coluna funcionarios_empresa', dict(colunas=COLUNAS[:22])),
        'cab-sobrando': ('uma coluna a mais no fim', dict(colunas=COLUNAS + ['extra'])),
        'cab-renomeada': ('setor_empresa com outro nome no cabeçalho', dict(cabecalho=renomeada)),
        'linha-curta': ('cabeçalho certo e uma linha sem a última coluna',
                        dict(estraga=lambda ls: [ls[0].rsplit(';', 1)[0]] + ls[1:])),
    }
    fora = [conjunto(nome, [pessoa(i) for i in range(1, 8)], 'todos', **k) for nome, (_, k) in recusados.items()]
    resultados = []

    def confere(nome, ok, detalhe=''):
        resultados.append((nome, bool(ok), detalhe))

    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        script = tmp / 'monta.py'
        script.write_text(receita('python'), encoding='utf-8')
        ps = receita('powershell')
        for c in conjuntos:
            c['_csv'] = tmp / (c['nome'] + '.csv')
            c['_meta'] = tmp / (c['nome'] + '.txt')
            # a planilha chega ao §5 já no formato do contrato: UTF-8 com BOM e uma quebra no fim
            c['_csv'].write_bytes(b'\xef\xbb\xbf' + (c['csv'] + '\n').encode('utf-8'))
            c['_meta'].write_bytes((c['meta'] + '\n').encode('utf-8'))
            destino = SAIDA / (c['nome'] + '.html')
            saida_py = montar_python(script, c, destino)
            confere('%s: Python grava' % c['nome'], 'confere: True' in saida_py and 'gravado: True' in saida_py and destino.exists(), saida_py)
            destino_ps = tmp / (c['nome'] + '.ps.html')
            saida_ps = montar_powershell(ps, tmp, c, destino_ps)
            confere('%s: PowerShell grava' % c['nome'], 'confere: True' in saida_ps and 'gravado: True' in saida_ps and destino_ps.exists(), saida_ps)
            confere('%s: Python e PowerShell gravam o mesmo arquivo, byte a byte' % c['nome'],
                    destino.exists() and destino_ps.exists() and destino.read_bytes() == destino_ps.read_bytes())
            inteiro = destino.read_text(encoding='utf-8')
            confere('%s: o painel é um documento completo' % c['nome'],
                    inteiro.startswith('<!doctype html>') and '<meta charset="utf-8">' in inteiro)
            confere('%s: nenhum marcador sobra na página' % c['nome'],
                    '{{TITULO}}' not in inteiro and '{{DADOS}}' not in inteiro)
            confere('%s: a página leva a planilha de 23 colunas, com o cabeçalho do contrato' % c['nome'],
                    re.search(r'\n\n%s(\n|</pre>)' % re.escape(';'.join(COLUNAS)), inteiro))
        for c in fora:
            c['_csv'] = tmp / (c['nome'] + '.csv')
            c['_meta'] = tmp / (c['nome'] + '.txt')
            c['_csv'].write_bytes(b'\xef\xbb\xbf' + (c['csv'] + '\n').encode('utf-8'))
            c['_meta'].write_bytes((c['meta'] + '\n').encode('utf-8'))
            destino = SAIDA / (c['nome'] + '.html')
            s = montar_python(script, c, destino)
            confere('%s (%s): a montagem grava; quem recusa é a página' % (c['nome'], recusados[c['nome']][0]),
                    'gravado: True' in s and destino.exists(), s)

        # o que NÃO pode ser gravado
        c = conjuntos[0]
        for nome, monta in (('Python', lambda **k: montar_python(script, c, **k)),
                            ('PowerShell', lambda **k: montar_powershell(ps, tmp, c, **k))):
            alvo = tmp / 'nao-deve-existir.html'
            s = monta(saida=alvo, md5='0' * 32)
            confere('%s: impressão digital errada não grava' % nome, 'gravado: False' in s and not alvo.exists(), s)
            original = c['_csv'].read_bytes()
            c['_csv'].write_bytes(original.replace(b'415-555-0101', b'415-555-0107', 1))
            assert c['_csv'].read_bytes() != original
            s = monta(saida=alvo)
            confere('%s: um dígito de telefone trocado na planilha não grava' % nome, 'gravado: False' in s and not alvo.exists(), s)
            c['_csv'].write_bytes(original)
            original = c['_meta'].read_bytes()
            c['_meta'].write_bytes(original.replace(b'recencia: ', b'recencia: 1,', 1))
            s = monta(saida=alvo)
            confere('%s: ordem de recência alterada não grava' % nome, 'gravado: False' in s and not alvo.exists(), s)
            c['_meta'].write_bytes(original)
            ruim = tmp / 'modelo-sem-marca.html'
            ruim.write_text(MODELO.read_text(encoding='utf-8').replace('{{DADOS}}', '{{OUTRA COISA}}'), encoding='utf-8')
            s = monta(saida=alvo, modelo=ruim)
            confere('%s: modelo sem os pontos de encaixe não grava' % nome, 'modelo inteiro: False' in s and not alvo.exists(), s)
            s = monta(saida=tmp / 'pasta-que-nao-existe' / 'painel.html')
            confere('%s: pasta de saída inexistente para com erro, sem dizer que gravou' % nome, 'gravado: True' not in s, s)
            s = monta(saida=alvo, modelo=tmp / 'modelo-que-nao-existe.html')
            confere('%s: modelo inexistente para com erro, sem falar em conferência' % nome,
                    'gravado' not in s and 'confere' not in s and not alvo.exists(), s)

        # as formas em que a planilha e a parte painel podem chegar: o resultado tem de ser o mesmo arquivo
        canonico = (SAIDA / 'cheio.html').read_bytes()
        formas = {
            'planilha sem BOM e com CRLF': (c['csv'].replace('\n', '\r\n').encode('utf-8'), (c['meta'] + '\n').encode('utf-8')),
            'parte painel com BOM, CRLF e linhas em branco no fim': (b'\xef\xbb\xbf' + (c['csv'] + '\n').encode('utf-8'),
                                                                      b'\xef\xbb\xbf' + (c['meta'].replace('\n', '\r\n') + '\r\n\r\n').encode('utf-8')),
        }
        pasta = tmp / 'pasta com espaço e acentuação'
        pasta.mkdir()
        for forma, (b_csv, b_meta) in formas.items():
            v = dict(c, _csv=pasta / 'planilha.csv', _meta=pasta / 'painel.txt')
            v['_csv'].write_bytes(b_csv)
            v['_meta'].write_bytes(b_meta)
            a, b = pasta / 'py.html', pasta / 'ps.html'
            montar_python(script, v, a)
            montar_powershell(ps, tmp, v, b)
            confere('%s, em pasta com espaço e acento: as duas receitas gravam o mesmo arquivo de sempre' % forma,
                    a.exists() and b.exists() and a.read_bytes() == canonico and b.read_bytes() == canonico)
            a.unlink(missing_ok=True)
            b.unlink(missing_ok=True)

    # o tema escuro está escrito duas vezes no modelo (preferência do sistema e escolha explícita): têm de ser iguais
    css = MODELO.read_text(encoding='utf-8')
    escuros = re.findall(r'\{\s*(--bg: #0f151b;.*?color-scheme: dark;)\s*\}', css, re.S)
    normal = [re.sub(r'\s+', ' ', e) for e in escuros]
    confere('modelo: os dois blocos do tema escuro têm exatamente os mesmos valores', len(normal) == 2 and normal[0] == normal[1], str(len(normal)))
    claros = set(re.findall(r'(--[a-z-]+):', css.split('@media (prefers-color-scheme: dark)')[0]))
    confere('modelo: toda cor do tema escuro existe no tema claro', len(normal) == 2 and set(re.findall(r'(--[a-z-]+):', normal[0])) <= claros)
    confere('modelo: nenhum endereço de fora (fonte, script, imagem)', not re.search(r'(src|href)\s*=\s*"https?:|@import|url\(', css))
    lidas = re.search(r'var COLUNAS = \[(.*?)\];', css, re.S)
    lidas = re.findall(r"'([a-z0-9_]+)'", lidas.group(1)) if lidas else []
    confere('modelo: confere o cabeçalho contra as mesmas 23 colunas deste gerador, na mesma ordem', lidas == COLUNAS, str(lidas))
    confere('modelo: cada ponto de encaixe aparece exatamente uma vez',
            css.count('{{TITULO}}') == 1 and css.count('{{DADOS}}') == 1)

    # aviso, não conferência: a consulta do §1 (outro arquivo) tem de escrever o cabeçalho que o modelo lê
    secao1 = RECEITAS.read_text(encoding='utf-8').split('## §1', 1)[1].split('## §2', 1)[0]
    cab = re.search(r"array\[('status'.*?)\]", secao1, re.S)
    da_consulta = re.findall(r"'([a-z0-9_]+)'", cab.group(1)) if cab else []
    # a faixa de funcionários é montada na consulta do §1 (não na view): limites e rótulos têm de ser os do contrato
    # (csv-cold-call.md), em ordem, com nulo/zero/negativo em branco e nunca com hífen
    faixas_sql = re.findall(r"when c\.company_headcount <= (\d+)\s+then '([^']*)'", secao1)
    acima = re.search(r"else '([^']*)' end", secao1.split('company_headcount <= 10000', 1)[-1])
    branco = re.search(r"when c\.company_headcount is null or c\.company_headcount <= 0 then null", secao1)
    confere('consulta do §1: faixas de funcionários com os limites e rótulos do contrato, em branco sem número, sem hífen',
            faixas_sql == [('10', '1 a 10'), ('50', '11 a 50'), ('200', '51 a 200'), ('500', '201 a 500'), ('1000', '501 a 1.000'),
                           ('5000', '1.001 a 5.000'), ('10000', '5.001 a 10.000')]
            and bool(acima) and acima.group(1) == 'mais de 10.000' and bool(branco)
            and [r for _, r in faixas_sql] + [acima.group(1) if acima else ''] == FAIXAS_FUNCIONARIOS
            and not any('-' in r for _, r in faixas_sql), str(faixas_sql))
    aviso = None if da_consulta == COLUNAS else (
        'o cabeçalho da consulta do §1 de receitas-cold-call.md (%d colunas) não é o que o modelo lê (%d). '
        'Até os dois andarem juntos, todo painel montado da lista real mostra a recusa.'
        % (len(da_consulta), len(COLUNAS)))

    # páginas que a página de testes abre para ver os estados de erro
    shutil.copyfile(MODELO, SAIDA / 'modelo.html')
    bom = (SAIDA / 'cheio.html').read_text(encoding='utf-8')
    (SAIDA / 'quebrado.html').write_text(bom.replace('pessoas_na_lista: 120', 'pessoas_na_lista: 119'), encoding='utf-8', newline='\n')
    esperado = {c['nome']: c['esperado'] for c in conjuntos}
    esperado['colunas'] = COLUNAS
    esperado['recusados'] = {nome: descricao for nome, (descricao, _) in recusados.items()}
    (SAIDA / 'esperado.json').write_text(json.dumps(esperado, ensure_ascii=False, indent=1), encoding='utf-8', newline='\n')

    falhas = [r for r in resultados if not r[1]]
    for nome, ok, detalhe in resultados:
        print(('OK    ' if ok else 'FALHA ') + nome + ('' if ok else '  -> ' + detalhe))
    print('\n%d de %d conferências da montagem passaram' % (len(resultados) - len(falhas), len(resultados)))
    if aviso:
        print('AVISO (integração, fora da contagem): ' + aviso)
    return 1 if falhas else 0


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    sys.exit(main())
