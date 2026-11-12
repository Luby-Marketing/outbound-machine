# Patches âncora-aborta sobre as funções da tarefa 2.0 (ajustes do review).
#
# Lê o espelho alertas_02_reconcile_v2.sql: o corpo de cada função vem do trecho 1 (a criação) e os patches
# vêm dos trechos seguintes, em ordem. Cada patch é um bloco `do $patch$` com:
#   v_sig    a assinatura;
#   v_antes  o md5 do corpo vivo esperado antes do patch;
#   v_depois o md5 esperado depois;
#   v_trocas pares (de, para), cada âncora tendo de aparecer exatamente uma vez.
#
# Usos:
#   python alertas_02_reconcile_v2.patches.py corpos
#       aplica, em memória, todos os patches do espelho aos corpos do trecho 1 e imprime o md5 vigente de cada
#       função, para comparar com md5(prosrc) no banco.
#   python alertas_02_reconcile_v2.patches.py gerar <nome_migracao> <arquivo_de_trocas.py> <saida.sql>
#       gera o texto de um patch novo a partir dos corpos vigentes: o arquivo de trocas define
#       TROCAS = [(funcao, assinatura, [(de, para), ...]), ...]; o texto de saída é o trecho a acrescentar ao
#       espelho e a enviar ao apply_migration.
import hashlib, os, re, sys

sys.stdout.reconfigure(encoding='utf-8', newline='\n')
AQUI = os.path.dirname(os.path.abspath(__file__))
ESPELHO = os.path.join(AQUI, 'alertas_02_reconcile_v2.sql')
MARCA = re.compile(r'^-- ===== TRECHO APLICADO.*$', re.M)


def trechos():
    txt = open(ESPELHO, encoding='utf-8', newline='').read()
    assert '\r' not in txt, 'espelho com CRLF'
    marcas = list(MARCA.finditer(txt))
    out = []
    for i, m in enumerate(marcas):
        ini = m.end() + 1
        fim = marcas[i + 1].start() if i + 1 < len(marcas) else len(txt)
        out.append((m.group(0), txt[ini:fim]))
    return out


def corpos_vigentes():
    ts = trechos()
    corpos = {m.group(1): m.group(2) for m in re.finditer(
        r'create function public\.(\w+)\(.*?\$fn\$(.*?)\$fn\$', ts[0][1], re.S)}
    for _, t in ts[1:]:
        for m in re.finditer(r'create function public\.(\w+)\(.*?\$fn\$(.*?)\$fn\$', t, re.S):
            corpos[m.group(1)] = m.group(2)
        for p in re.finditer(r'do \$patch\$(.*?)end \$patch\$;', t, re.S):
            bloco = p.group(1)
            fn = re.search(r"v_sig\s+text := 'public\.(\w+)\(", bloco).group(1)
            antes = re.search(r"v_antes\s+text := '([0-9a-f]{32})'", bloco).group(1)
            depois = re.search(r"v_depois\s+text := '([0-9a-f]{32})'", bloco).group(1)
            assert md5(corpos[fn]) == antes, f'{fn}: md5 antes {md5(corpos[fn])} <> {antes}'
            for de, para in re.findall(r'\[\$de\$(.*?)\$de\$, \$para\$(.*?)\$para\$\]', bloco, re.S):
                n = corpos[fn].count(de)
                assert n == 1, f'{fn}: âncora aparece {n} vez(es): {de[:60]!r}'
                corpos[fn] = corpos[fn].replace(de, para)
            assert md5(corpos[fn]) == depois, f'{fn}: md5 depois {md5(corpos[fn])} <> {depois}'
    return corpos


def md5(s):
    return hashlib.md5(s.encode('utf-8')).hexdigest()


def gerar(nome, arq_trocas, saida):
    ns = {}
    exec(open(arq_trocas, encoding='utf-8').read(), ns)
    corpos = corpos_vigentes()
    blocos = []
    for fn, sig, pares in ns['TROCAS']:
        antes = md5(corpos[fn])
        novo = corpos[fn]
        for de, para in pares:
            assert '$de$' not in de + para and '$para$' not in de + para
            n = novo.count(de)
            assert n == 1, f'{fn}: âncora aparece {n} vez(es): {de[:60]!r}'
            novo = novo.replace(de, para)
        corpos[fn] = novo
        trocas = ',\n    '.join(f'[$de${de}$de$, $para${para}$para$]' for de, para in pares)
        blocos.append(f"""do $patch$
declare
  v_sig    text := '{sig}';
  v_antes  text := '{antes}';
  v_depois text := '{md5(novo)}';
  v_trocas text[] := array[
    {trocas}
  ];
  v_def text;
  v_src text;
  v_n   integer;
  i     integer;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_antes then
    raise exception '{nome}: % mudou (md5 % <> %); conferir antes de aplicar', v_sig, coalesce(md5(v_src), 'ausente'), v_antes;
  end if;
  v_def := pg_get_functiondef(to_regprocedure(v_sig));
  for i in 1 .. array_length(v_trocas, 1) loop
    v_n := (length(v_def) - length(replace(v_def, v_trocas[i][1], ''))) / length(v_trocas[i][1]);
    if v_n <> 1 then
      raise exception '{nome}: âncora % de % aparece % vez(es)', i, v_sig, v_n;
    end if;
    v_def := replace(v_def, v_trocas[i][1], v_trocas[i][2]);
  end loop;
  execute v_def;
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_depois then
    raise exception '{nome}: corpo novo de % com md5 % (esperado %)', v_sig, md5(v_src), v_depois;
  end if;
end $patch$;
""")
    texto = ns.get('ANTES', '') + '\n'.join(blocos) + ns.get('EXTRA', '') + "\nnotify pgrst, 'reload schema';\n"
    open(saida, 'w', encoding='utf-8', newline='\n').write(texto)
    print('gerado', saida, 'md5', md5(texto), 'bytes', len(texto.encode('utf-8')))
    for fn, _, _ in ns['TROCAS']:
        print(' ', fn, md5(corpos[fn]))


if __name__ == '__main__':
    if sys.argv[1] == 'corpos':
        for fn, c in sorted(corpos_vigentes().items()):
            print(fn, md5(c))
    elif sys.argv[1] == 'gerar':
        gerar(sys.argv[2], sys.argv[3], sys.argv[4])
