# Receitas da lista de ligação (bastidor)

Os comandos exatos da skill `lista-cold-call` (comando `/cold-call`). Tudo por `execute_sql` no projeto `pbvjsixlqnuzcnqahbxu`. O usuário
nunca vê nada deste arquivo: nem o SQL, nem os nomes de coluna, nem as chaves do resumo.

São **duas** operações no banco e só duas: `§1` lê, `§3` registra. `§2` grava e confere o arquivo no
computador (não toca no banco), `§4` é a mesma leitura do `§1`, em partes, para quando a resposta vem cortada,
e `§5` monta o painel a partir da planilha já conferida (também sem tocar no banco).

## §1 Leitura — a única consulta

Troque **só o bloco `p`**. O resto vai como está: a ordem das colunas, o separador e a ordenação são o
contrato do arquivo (`csv-cold-call.md`), e a consulta lê a fila **uma vez** para tirar dela o resumo, as
linhas e a conferência — por isso os três sempre batem entre si.

| Parâmetro | Valores | Para quê |
|---|---|---|
| `mercado` | `'br'`, `'us'` ou `null` | o recorte pedido; `null` = todos |
| `de`, `ate` | `1`, `null` | só mudam na leitura em partes (`§4`) |
| `sep` | `';'` | separador do arquivo; não mude sem mudar o contrato |

```sql
with p as (
  select null::text as mercado,   -- 'br', 'us' ou null (todos)
         1::int     as de,        -- primeira linha desta resposta
         null::int  as ate,       -- última linha desta resposta; null = até o fim
         ';'::text  as sep
),
fila as materialized (            -- a única leitura da fila, com colunas explícitas
  select q.pk, q.first_name, q.last_name, q.company, q.title, q.email, q.linkedin_url,
         q.pts_7d, q.pts_14d, q.pts_30d, q.faixa, q.motivo, q.last_signal_at,
         q.market, q.market_ambiguo, q.country, q.phone, q.phone_status,
         q.status_lista, q.primeira_entrega_em, q.faixa_ultima_entrega, q.subiu_de_faixa,
         q.nota_bloqueio, q.nota_hubspot, q.phone_dnc, q.company_domain, q.company_linkedin_url,
         q.company_industry, q.company_headcount
    from ob_cold_call_queue q
),
rot (faixa, rotulo) as (
  values ('ligar_urgente', 'ligar urgente'), ('ligar', 'ligar'), ('aquecer', 'aquecer'), ('cadencia', 'cadência')
),
rec as materialized (             -- o recorte pedido, já na ordem de entrega
  select f.*,
         ra.rotulo as faixa_rot, rb.rotulo as faixa_ant_rot,
         nullif(concat_ws(' | ',
           'empresa na lista de bloqueio: ' || f.nota_bloqueio,
           f.nota_hubspot,
           case when f.phone_dnc then 'telefone em lista de não-ligar (DNC): confirmar antes de ligar' end,
           case when f.market_ambiguo then 'mercado a confirmar (campanhas do Brasil e dos EUA)' end), '') as atencao,
         row_number() over (order by f.pts_30d desc, (f.status_lista = 'novo') desc,
                                     f.subiu_de_faixa desc, f.last_signal_at desc, f.pk) as n
    from fila f
    cross join p
    join rot ra on ra.faixa = f.faixa
    left join rot rb on rb.faixa = f.faixa_ultima_entrega
   where p.mercado is null or f.market = p.mercado
),
linhas as materialized (          -- uma linha de arquivo por pessoa, já com as aspas certas
  select c.n, c.pk,
         (select string_agg(case when position('"' in x.t) > 0 or position(p.sep in x.t) > 0
                                 then '"' || replace(x.t, '"', '""') || '"' else x.t end,
                            p.sep order by u.i)
            from unnest(array[
                   c.status_lista,
                   to_char(c.primeira_entrega_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'),
                   case when c.subiu_de_faixa then 'sim' else 'não' end,
                   c.faixa_ant_rot,
                   c.faixa_rot,
                   c.pts_30d::text, c.pts_14d::text, c.pts_7d::text,
                   concat_ws(' ', c.first_name, c.last_name),
                   c.company, c.title, c.phone, c.linkedin_url, c.email,
                   upper(c.market), c.country, c.motivo,
                   to_char(c.last_signal_at at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'),
                   c.atencao,
                   c.company_domain, c.company_linkedin_url,
                   c.company_industry,
                   case when c.company_headcount is null or c.company_headcount <= 0 then null
                        when c.company_headcount <= 10    then '1 a 10'
                        when c.company_headcount <= 50    then '11 a 50'
                        when c.company_headcount <= 200   then '51 a 200'
                        when c.company_headcount <= 500   then '201 a 500'
                        when c.company_headcount <= 1000  then '501 a 1.000'
                        when c.company_headcount <= 5000  then '1.001 a 5.000'
                        when c.company_headcount <= 10000 then '5.001 a 10.000'
                        else 'mais de 10.000' end   -- faixa com "a", nunca hífen: o Excel lê 1-10 como data
                 ]) with ordinality as u(val, i)
           cross join lateral (   -- quebra de linha dentro do campo vira espaço: uma pessoa, uma linha
             select btrim(regexp_replace(coalesce(u.val, ''), '[\r\n\t]+', ' ', 'g')) as b
           ) l
           cross join lateral (   -- texto que a planilha leria como fórmula ganha um apóstrofo; o telefone
             select case when l.b ~ '^[=+@-]'              -- (coluna 12) só escapa se tiver cara de telefone
                          and not (u.i = 12 and l.b ~ '^\+[0-9(][0-9 ().-]*$')
                         then '''' || l.b else l.b end as t
           ) x) as linha
    from rec c cross join p
),
cab as (
  select array_to_string(array['status','primeira_entrega','subiu_de_faixa','faixa_anterior','faixa',
                               'pts_30d','pts_14d','pts_7d','nome','empresa','cargo','telefone','linkedin',
                               'email','mercado','pais','motivo','ultimo_sinal','atencao',
                               'site_empresa','linkedin_empresa','setor_empresa','funcionarios_empresa'], p.sep) as linha
    from p
),
jan as (                          -- pessoas por faixa em cada janela; nulo = sem sinal real na janela, fica de fora
  select w.ord, w.janela,
         count(*) filter (where x.pts >= 5) as urgente,
         count(*) filter (where x.pts = 4)  as ligar,
         count(*) filter (where x.pts = 3)  as aquecer,
         count(*) filter (where x.pts <= 2) as cadencia,
         count(x.pts)                        as com_sinal
    from (values (1, '30 dias'), (2, '14 dias'), (3, '7 dias')) w(ord, janela)
    left join lateral (
      select case w.ord when 1 then r.pts_30d when 2 then r.pts_14d else r.pts_7d end as pts from rec r
    ) x on true
   group by w.ord, w.janela
),
tot as (
  select count(*) as pessoas,
         count(*) filter (where market = 'br') as br,
         count(*) filter (where market = 'us') as us,
         count(*) filter (where status_lista = 'novo') as novas,
         count(*) filter (where status_lista = 'antigo') as antigas,
         count(*) filter (where subiu_de_faixa) as subiram,
         count(phone) as com_tel,
         count(*) filter (where phone is null) as sem_tel,
         count(*) filter (where phone is null and phone_status = 'pendente') as tel_buscando,
         count(*) filter (where phone is null and phone_status = 'nao_encontrado') as tel_nao_achou,
         count(*) filter (where phone is null and phone_status = 'nao_tentado') as tel_nao_buscado,
         count(atencao) as com_atencao,
         count(nota_bloqueio) as at_bloqueio,
         count(nota_hubspot) as at_hubspot,
         count(*) filter (where market_ambiguo) as at_mercado,
         count(*) filter (where phone_dnc) as at_nao_ligar
    from rec
),
arq as materialized (             -- o arquivo inteiro, como texto: cabeçalho + todas as linhas
  select (select linha from cab) || coalesce(E'\n' || (select string_agg(l.linha, E'\n' order by l.n) from linhas l), '') as texto
),
painel (ord, texto) as (          -- o que o painel mostra além das linhas; recencia = as linhas, do sinal mais recente ao mais antigo
  select 1, 'titulo: Lista de ligação ' || case p.mercado when 'br' then 'Brasil' when 'us' then 'EUA' else 'Brasil e EUA' end
            || ' ' || to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') from p
  union all select 2, 'mercado: ' || coalesce(p.mercado, 'todos') from p
  union all select 3, 'gerado_em: ' || to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') || ' (horário de Brasília)'
  union all select 4, 'pessoas_na_lista: ' || t.pessoas from tot t
  union all select 5, 'recencia:' || coalesce(' ' || (select string_agg(r.n::text, ',' order by r.last_signal_at desc, r.n) from rec r), '')
),
resumo (ord, texto) as (
  select 1, 'mercado: ' || coalesce(p.mercado, 'todos') from p
  union all select 2, 'gerado_em: ' || to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') || ' (horário de Brasília)'
  union all select 3, 'arquivo: cold-call-' || coalesce(p.mercado, 'geral') || '-' || to_char(now() at time zone 'America/Sao_Paulo', 'YYYY-MM-DD') || '.csv' from p
  union all select 4, 'rotulo_da_lista: cold-call-' || coalesce(p.mercado, 'geral') || '-' || to_char(now() at time zone 'America/Sao_Paulo', 'YYYY-MM-DD-HH24MI') from p
  union all select 5, 'pessoas_na_lista: ' || t.pessoas from tot t
  union all select 6, 'fila_inteira: ' || count(*) || ' (br ' || count(*) filter (where market = 'br') || ', us ' || count(*) filter (where market = 'us') || ')' from fila
  union all select 7, 'lista_por_mercado: br ' || t.br || ', us ' || t.us from tot t
  union all select 10 + j.ord, 'faixas_' || replace(j.janela, ' ', '_') || ': ligar_urgente ' || j.urgente || ', ligar ' || j.ligar
                   || ', aquecer ' || j.aquecer || ', cadencia ' || j.cadencia || ', pessoas_com_sinal ' || j.com_sinal from jan j
  union all select 20, 'novas: ' || t.novas || ', antigas: ' || t.antigas || ', subiram_de_faixa: ' || t.subiram from tot t
  union all select 21, 'com_telefone: ' || t.com_tel || coalesce(' (' || round(100.0 * t.com_tel / nullif(t.pessoas, 0)) || '% da lista)', '')
                   || ', sem_telefone: ' || t.sem_tel || ' (busca_em_andamento ' || t.tel_buscando
                   || ', busca_nao_encontrou ' || t.tel_nao_achou || ', ainda_nao_buscado ' || t.tel_nao_buscado || ')' from tot t
  union all select 22, 'com_ponto_de_atencao: ' || t.com_atencao || ' (empresa_bloqueada ' || t.at_bloqueio || ', hubspot ' || t.at_hubspot
                   || ', mercado_a_confirmar ' || t.at_mercado || ', telefone_nao_ligar ' || t.at_nao_ligar || ')' from tot t
  union all select 23, 'md5_do_arquivo: ' || md5(a.texto) from arq a
  union all select 24, 'linhas_nesta_resposta: ' || coalesce(min(l.n)::text, '0') || ' a ' || coalesce(max(l.n)::text, '0') || ' de ' || (select pessoas from tot)
                   from linhas l cross join p where l.n between coalesce(p.de, 1) and coalesce(p.ate, 2147483647)
  union all select 25, 'md5_dos_pks: ' || md5('{' || coalesce((select string_agg(l.pk, ',' order by l.n) from linhas l), '') || '}')
  union all select 26, 'md5_do_painel: ' || md5((select string_agg(pn.texto, E'\n' order by pn.ord) from painel pn) || E'\n\n' || a.texto) from arq a
)
select s.parte, s.conteudo from (
  select 1 as bloco, r.ord::bigint as n, 'resumo' as parte, r.texto as conteudo from resumo r
  union all select 2, 0, 'cabecalho', c.linha from cab c
  union all select 3, l.n, 'linha', l.linha from linhas l cross join p
                    where l.n between coalesce(p.de, 1) and coalesce(p.ate, 2147483647)
  union all select 4, 0, 'pks', '{' || coalesce(string_agg(l.pk, ',' order by l.n), '') || '}' from linhas l cross join p
                    where l.n between coalesce(p.de, 1) and coalesce(p.ate, 2147483647)
  union all select 5, pn.ord, 'painel', pn.texto from painel pn
) s
order by s.bloco, s.n;
```

### O que volta

Linhas `parte` / `conteudo`, nesta ordem:

| `parte` | Quantas | O que é |
|---|---|---|
| `resumo` | 17 | uma medida por linha, no formato `chave: valor` (tabela abaixo) |
| `cabecalho` | 1 | a primeira linha do arquivo |
| `linha` | uma por pessoa | a linha do arquivo, **pronta**: copie como veio |
| `pks` | 1 | os identificadores das pessoas desta resposta, na mesma ordem, já no formato que o `§3` espera |
| `painel` | 5 | o cabeçalho do painel, no formato `chave: valor`: título, mercado, data e hora, total de pessoas e `recencia` (os números de **todas** as linhas, do sinal mais recente para o mais antigo; é dela que a página tira a aba Top 50, inclusive com filtro ligado). Só é usado no `§5`; é sempre o da lista inteira, mesmo na leitura em partes. Como leva a hora da leitura, **faz par com o `md5_do_painel` da mesma resposta** |

As chaves do `resumo`:

| Chave | Significado |
|---|---|
| `mercado` | o recorte lido (`br`, `us` ou `todos`) |
| `gerado_em` | data e hora da leitura, horário de Brasília |
| `arquivo` | o nome do arquivo a gravar |
| `rotulo_da_lista` | o rótulo sugerido para o registro (`§3`); único por minuto |
| `pessoas_na_lista` | quantas pessoas saem nesta lista — tem de ser igual ao número de linhas do arquivo |
| `fila_inteira` | quantas pessoas há na fila somando os dois mercados; serve para os casos de borda |
| `lista_por_mercado` | divisão da lista entre Brasil e EUA |
| `faixas_30_dias`, `faixas_14_dias`, `faixas_7_dias` | pessoas por faixa em cada janela; `pessoas_com_sinal` é o total da janela |
| `novas`, `antigas`, `subiram_de_faixa` | nunca saíram numa lista · já saíram · já saíram e hoje estão numa faixa mais quente |
| `com_telefone`, `sem_telefone` | com a porcentagem da lista que tem telefone; e, dentro de quem não tem: busca em andamento · busca que não encontrou · ainda não buscado |
| `com_ponto_de_atencao` | pessoas com alguma nota na coluna `atencao`, e de que tipo (os quatro tipos somam mais que o total quando a mesma pessoa tem dois avisos). `telefone_nao_ligar` = o número mostrado está na lista de não-ligar do Apollo (marca gravada pela busca de telefone desde 14/10/2026; números mais antigos ou de outra origem não têm a marca) |
| `md5_do_arquivo` | a impressão digital do arquivo **inteiro** (cabeçalho + todas as linhas), para o `§2` |
| `linhas_nesta_resposta` | de qual a qual linha esta resposta trouxe |
| `md5_dos_pks` | a impressão digital da lista **inteira** de identificadores, para o `§3` |
| `md5_do_painel` | a impressão digital do painel **inteiro** (a parte `painel` **desta resposta** + o arquivo), para o `§5`. Muda de uma leitura para a outra, porque o cabeçalho leva a hora |

As faixas das janelas de 14 e de 7 dias usam os mesmos cortes da faixa de 30 dias (5 ou mais · 4 · 3 · até 2),
que são os da régua. Se a régua mudar, são **dois** os pontos da skill a acompanhar: os cortes desta consulta
(o bloco `jan`; a faixa de 30 dias já vem pronta da fila) e o bloco `COMO-PONTUA` de
`mensagens-cold-call.md`, que mostra a régua ao usuário no começo de cada geração — os pontos de cada sinal, o
descarte das aberturas e cliques automáticos, os cortes das faixas e o que as janelas querem dizer.

### Como interpretar um erro ou um zero

| O que voltou | O que é | Mensagem |
|---|---|---|
| erro dizendo que `ob_cold_call_queue` não existe, ou permissão negada | a fila não está disponível nesta conexão | `FILA-INDISPONIVEL` |
| `pessoas_na_lista: 0` e `fila_inteira: 0` | ninguém com sinal real nos últimos 30 dias | `FILA-VAZIA` |
| `pessoas_na_lista: 0` e `fila_inteira` maior que zero | o mercado pedido está vazio; o outro tem gente | `MERCADO-VAZIO` |

⛔ **Se a fila não responder, pare.** Não monte a lista por outro caminho — nem pela fila antiga da jornada
(`cold_call_queue`), nem somando aberturas direto das tabelas do motor. A pontuação e o filtro de abertura
automática só existem na fila; qualquer atalho devolve uma lista inflada por robô, com cara de lista certa.

## §2 Gravar e conferir o arquivo

### Gravar

O arquivo é a parte `cabecalho` seguida das partes `linha`, uma por linha, na ordem em que vieram. Como elas
chegam até você depende do tamanho da lista:

- **A resposta veio salva num arquivo** pelo ambiente, por ser grande — é o comum com a lista inteira. Não
  copie à mão: leia esse arquivo com um script, separe as partes pelo campo `parte` e grave o CSV direto. É
  mais rápido e não há o que errar na cópia. Guarde a parte `pks` num arquivo de apoio para o `§3`, a parte
  `painel` em outro para o `§5`, e traga para a conversa só as 17 linhas do `resumo`.
- **A resposta veio inteira na conversa** (lista pequena): grave o cabeçalho e as linhas exatamente como
  vieram.

Scripts e arquivos de apoio ficam na sua área temporária, **não** na pasta em que o usuário recebe a
planilha: lá só entra o CSV.

### Conferir

A leitura passa pelas suas mãos: o banco devolve as linhas e você as grava. É o único ponto em que um dígito
de telefone pode sair trocado, então o arquivo é conferido contra a impressão digital que o banco calculou.

Rode **um** dos dois, conforme o que a máquina tiver, passando o `md5_do_arquivo` do resumo. Os dois fazem a
mesma coisa: contam as pessoas, calculam o `md5` e, **só se ele bater**, deixam o arquivo na codificação do
contrato (UTF-8 com BOM, fim de linha simples). Arquivo que não bateu fica como estava.

PowerShell (Windows):

```powershell
$ErrorActionPreference = 'Stop'
$f = '<caminho do arquivo>'; $esperado = '<md5_do_arquivo>'
$t = [IO.File]::ReadAllText($f, [Text.UTF8Encoding]::new($false)).TrimStart([char]0xFEFF).Replace("`r`n", "`n").TrimEnd("`n")
$h = -join ([Security.Cryptography.MD5]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($t)) | ForEach-Object { $_.ToString('x2') })
if ($h -eq $esperado) { [IO.File]::WriteAllText($f, $t + "`n", [Text.UTF8Encoding]::new($true)) }
"pessoas $(($t -split "`n").Count - 1) | md5 $h | confere: $($h -eq $esperado)"
```

Python (qualquer sistema) — grave num arquivo temporário e rode passando o caminho do CSV e o `md5_do_arquivo`:

```python
import hashlib, sys
caminho, esperado = sys.argv[1], sys.argv[2]
bom = b'\xef\xbb\xbf'
bruto = open(caminho, 'rb').read()
texto = (bruto[3:] if bruto.startswith(bom) else bruto).replace(b'\r\n', b'\n').rstrip(b'\n')
md5 = hashlib.md5(texto).hexdigest()
if md5 == esperado:
    open(caminho, 'wb').write(bom + texto + b'\n')
print('pessoas', len(texto.split(b'\n')) - 1, '| md5', md5, '| confere:', md5 == esperado)
```

O que tem de sair: `confere: True` e `pessoas` igual a `pessoas_na_lista` do resumo.

Se não conferir, **regrave o arquivo a partir da resposta do banco** (não de memória) e confira de novo. Se
continuar diferente, leia em partes (`§4`) e regrave. Arquivo que não passou na conferência **não é
entregue** e **não tem pergunta de registro**: diga isso ao usuário com a mensagem `ARQUIVO-NAO-CONFERE`.

Sem terminal nenhum: comece o conteúdo do arquivo pelo caractere BOM (U+FEFF), releia o arquivo gravado,
conte as linhas e compare com `pessoas_na_lista`. Diga ao usuário que a conferência foi só pela contagem.

## §3 Registro da lista entregue — a única escrita

Só depois do "sim" e do nome de quem opera. São duas chamadas iguais, mudando o último argumento: a primeira
confere e **não grava**; a segunda grava.

Os identificadores passam pelas suas mãos do mesmo jeito que as linhas do arquivo, então a chamada confere a
impressão digital deles antes de fazer qualquer coisa: se um único caractere estiver diferente do que o
banco entregou no `§1`, **nada é chamado**.

```sql
with a as (
  select '<pks>'::text as t                  -- a parte `pks` do §1, inteira, com as chaves
),
x as materialized (
  select md5(a.t) = '<md5_dos_pks>' as pks_conferem,     -- o `md5_dos_pks` do resumo
         case when md5(a.t) = '<md5_dos_pks>'
              then ob_cold_call_register_delivery(
                     a.t::text[],
                     '<rotulo da lista>',      -- o `rotulo_da_lista` do resumo (ou o que o usuário pediu)
                     '<formato>',              -- 'csv' ou 'painel': o que foi entregue (os dois → 'csv')
                     '<nome de quem opera>',   -- perguntado
                     true)                     -- true = só confere · false = grava
         end as r
    from a
)
select pks_conferem, r,
       to_char((r->>'delivered_at')::timestamptz at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as registrado_em
  from x;
```

No rótulo e no nome, apóstrofo vira dois (`O'Brien` → `O''Brien`): os dois entram no SQL como texto.

**`pks_conferem` falso** (e `r` vazio): os identificadores foram copiados errado. Refaça a partir da parte
`pks` do `§1` — do arquivo de apoio, se você guardou um — e confira de novo. Não grave, e não trate como
"pessoa que saiu da fila".

Com `pks_conferem` verdadeiro, o que vem em `r` e o que fazer com cada número:

| Campo | Significado | Conferência |
|---|---|---|
| `solicitados` | quantas pessoas você enviou | igual a `pessoas_na_lista` |
| `na_fila` | quantas ainda estão na fila agora | — |
| `fora_da_fila` | quem saiu da fila entre a leitura e agora | não impede o registro; conte e avise (`FORA-DA-FILA`) |
| `ja_registrados` | quantas já têm registro **com este rótulo** | numa lista nova tem de ser zero. Maior que zero = o rótulo já foi usado: veja abaixo |
| `a_registrar` | quantas a gravação vai incluir | — |
| `registrados` | quantas foram gravadas (zero na conferência) | é o número que você relata |

**Os números que você relata são os da segunda chamada** (a que grava): `registrados`, o tamanho de
`fora_da_fila` e `registrado_em`, que já vem no horário de Brasília. Alguém pode sair da fila entre a
conferência e a gravação; a segunda chamada é a que diz o que ficou no banco.

**Rótulo já usado** (`ja_registrados` maior que zero): o registro é reconhecido pelo rótulo, então repetir um
rótulo faz a lista de hoje ser tratada como "já registrada" e ninguém é marcado. Se for esta mesma lista
sendo registrada pela segunda vez, não há o que fazer — use `JA-REGISTRADA`. Se for outra lista, acrescente
um sufixo ao rótulo (`-2`) e confira de novo.

**Só registre a última lista entregue nesta conversa**, em planilha ou em painel. Os identificadores e o
`md5_dos_pks` vêm da resposta do `§1` que gerou aquela lista; se houve mais de uma geração na conversa, valem
os da última entregue. Lista de outra conversa não dá para registrar: gere uma nova.

**Erro de permissão ao gravar** (a conexão só permite leitura): nada foi gravado. Use
`SEM-PERMISSAO-DE-ESCRITA` — a lista continua válida, só não ficou marcada.

⛔ Nenhuma outra escrita existe nesta skill. Não insira, não altere e não apague nada à mão em tabela
nenhuma — nem para "corrigir" um registro feito por engano. Desfazer um registro é operação manual de quem
cuida do motor, localizada pelo rótulo.

## §4 Leitura em partes (só quando a resposta não cabe)

Use este caminho se o `§1` voltar **cortado**, for **recusado pelo tamanho** ou chegar faltando linhas
(`linhas_nesta_resposta` diz o intervalo). Resposta salva em arquivo pelo ambiente **não** é este caso: ela
está inteira, e o `§2` diz como aproveitá-la.

1. Rode a mesma consulta com `de` e `ate` no bloco `p`: `1` a `100`, depois `101` a `200`, e assim por diante,
   até cobrir `pessoas_na_lista`.
2. Junte as partes `linha` na ordem e as partes `pks` na ordem (cada resposta traz os `pks` das suas linhas;
   ao juntar, fica uma lista só entre chaves, separada por vírgula, sem espaço).
3. **O `md5_do_arquivo` e o `md5_dos_pks` têm de ser os mesmos em todas as respostas.** Eles são sempre os da
   lista inteira; se mudarem de uma resposta para a outra, a fila mudou no meio da leitura — recomece do `1`.
4. **A parte `painel` e o `md5_do_painel` são um par: guarde os dois da ÚLTIMA resposta, e só dela.** O
   cabeçalho do painel leva a hora da leitura, então ele e a impressão digital dele mudam de uma resposta
   para a outra mesmo com a fila parada. Isso não é sinal de fila alterada, e não é motivo para recomeçar:
   quem diz se a fila mudou é o `md5_do_arquivo`. Misturar a parte `painel` de uma resposta com o
   `md5_do_painel` de outra é que faz o `§5` recusar um painel certo.

A conferência do `§2` vale do mesmo jeito para o arquivo montado em partes, a do `§3` para os
identificadores juntados e a do `§5` para o painel.

## §5 Montar o painel (não toca no banco)

O painel é **a mesma planilha, vista de outro jeito**: uma página pronta (`painel-template.html`, ao lado deste
arquivo) que recebe, embutidos, o arquivo conferido no `§2` e a parte `painel` do `§1`. Não há segunda leitura
e nada é digitado dentro da página: o script abaixo encaixa os dois textos, e só encaixa se a impressão digital
do conjunto bater com o `md5_do_painel` do resumo.

### O que você precisa ter

| Item | De onde vem |
|---|---|
| a planilha **já conferida** | o arquivo do `§2`. Se o usuário só quer o painel, grave e confira a planilha na sua área temporária: ela é a fonte do painel e não é entregue |
| a parte `painel` | um arquivo de texto **em UTF-8** com as 5 linhas da parte `painel`, uma por linha, **como vieram** e na ordem em que vieram. Grave pelo mesmo script que separa as linhas da planilha; gravado em outra codificação, os acentos mudam e a conferência recusa um painel certo |
| o `md5_do_painel` | do resumo **da mesma resposta** de onde veio a parte `painel` |
| o modelo | `references/painel-template.html`, na pasta desta skill |

### Onde o painel fica

Na pasta de trabalho da sessão, onde iria a planilha: é um documento completo, que abre com dois cliques em
qualquer navegador, sem internet. O nome é o da planilha com `.html` no lugar de `.csv`
(`cold-call-us-2026-10-13.html`). Se já existir um arquivo com esse nome, grave com a hora no fim, como na
planilha.

### Montar

Rode **um** dos dois, com caminhos completos. Os dois fazem a mesma coisa e gravam o mesmo arquivo, byte a
byte: juntam a parte `painel` e a planilha, calculam o `md5` e, **só se ele bater**, gravam a página.

PowerShell (Windows):

```powershell
$ErrorActionPreference = 'Stop'
$modelo = '<pasta da skill>\references\painel-template.html'; $csv = '<planilha conferida>'; $meta = '<arquivo com a parte painel>'
$esperado = '<md5_do_painel>'; $saida = '<arquivo .html de saída>'
$u = [Text.UTF8Encoding]::new($false)
function Ler($c) { [IO.File]::ReadAllText($c, $u).TrimStart([char]0xFEFF).Replace("`r`n", "`n").Trim("`n") }
function Esc($s) { $s.Replace('&', '&amp;').Replace('<', '&lt;') }
function Vezes($s, $p) { ($s.Length - $s.Replace($p, '').Length) / $p.Length }
$m = Ler $meta; $dados = $m + "`n`n" + (Ler $csv); $html = Ler $modelo
$h = -join ([Security.Cryptography.MD5]::Create().ComputeHash($u.GetBytes($dados)) | ForEach-Object { $_.ToString('x2') })
$titulo = ($m -split "`n" | Where-Object { $_.StartsWith('titulo: ') } | Select-Object -First 1)
$inteiro = ((Vezes $html '{{TITULO}}') -eq 1) -and ((Vezes $html '{{DADOS}}') -eq 1) -and [bool]$titulo
$ok = ($h -eq $esperado) -and $inteiro
if ($ok) {
  [IO.File]::WriteAllText($saida, $html.Replace('{{TITULO}}', (Esc $titulo.Substring(8))).Replace('{{DADOS}}', (Esc $dados)) + "`n", $u)
}
"md5 $h | confere: $($h -eq $esperado) | modelo inteiro: $inteiro | gravado: $ok"
```

Python (qualquer sistema) — grave num arquivo temporário e rode passando, nesta ordem: o modelo, a planilha,
o arquivo com a parte `painel`, o `md5_do_painel` e o arquivo de saída:

```python
import hashlib, sys
modelo, csv, meta, esperado, saida = sys.argv[1:6]
def ler(caminho):
    bruto = open(caminho, 'rb').read()
    return (bruto[3:] if bruto.startswith(b'\xef\xbb\xbf') else bruto).replace(b'\r\n', b'\n').strip(b'\n').decode('utf-8')
def esc(s):
    return s.replace('&', '&amp;').replace('<', '&lt;')
m, html = ler(meta), ler(modelo)
dados = m + '\n\n' + ler(csv)
md5 = hashlib.md5(dados.encode('utf-8')).hexdigest()
titulo = next((l for l in m.split('\n') if l.startswith('titulo: ')), '')
inteiro = html.count('{{TITULO}}') == 1 and html.count('{{DADOS}}') == 1 and bool(titulo)
ok = md5 == esperado and inteiro
if ok:
    html = html.replace('{{TITULO}}', esc(titulo[8:])).replace('{{DADOS}}', esc(dados))
    open(saida, 'wb').write((html + '\n').encode('utf-8'))
print('md5', md5, '| confere:', md5 == esperado, '| modelo inteiro:', inteiro, '| gravado:', ok)
```

O que tem de sair: `confere: True`, `modelo inteiro: True` e `gravado: True`. Se o script
**parar com erro** (arquivo que não existe, pasta de saída que não existe, sem permissão), nada foi gravado:
é erro de caminho, não de conferência — corrija o caminho e rode de novo.

- Na receita PowerShell, apóstrofo dentro de um caminho vira dois (`C:\Users\D''Avila\...`). Cole a receita
  direto no terminal; se preferir gravá-la num arquivo `.ps1`, grave em UTF-8 **com BOM**, senão um caminho
  com acento chega trocado.

- **`confere: False`** — a planilha ou a parte `painel` não é a que o banco entregou. Refaça o arquivo da parte
  `painel` a partir da resposta do `§1` (cinco linhas, sem espaço sobrando, na ordem) e confira de novo a
  planilha pelo `§2`. Persistindo, o painel **não é entregue** (`PAINEL-NAO-CONFERE`) — a planilha, se passou
  no `§2`, continua valendo.
- **`modelo inteiro: False`** — o arquivo indicado como modelo não tem os dois pontos de encaixe (o do
  título e o dos dados), cada um uma vez: não é o modelo desta skill, ou alguém mexeu
  neles. A conferência só olha esses pontos; ela **não** garante que o resto da página está intacto. Não
  tente consertar a página: diga que o painel não pôde ser montado (`PAINEL-NAO-CONFERE`) e ofereça a
  planilha.

### O que não fazer com o painel

- ⛔ **Não reescreva a página nem copie os dados para dentro dela à mão.** O modelo já foi testado nos dois
  temas, no celular e pelo teclado; e a cópia à mão é exatamente o ponto em que um dígito de telefone sai
  trocado.
- ⛔ **Não publique o painel** com nenhuma ferramenta de publicação de páginas, nem como página privada: ele é
  entregue como arquivo (trava 3 do `SKILL.md`).
- ⛔ **Não abra nem despeje o arquivo montado na conversa**: ele traz a lista inteira, e o que a saída do
  script diz já basta.
