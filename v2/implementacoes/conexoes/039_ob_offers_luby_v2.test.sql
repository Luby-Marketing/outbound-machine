-- =============================================================================
-- 039_ob_offers_luby_v2.test.sql - Tarefa 1.0 (prd-site-empresa-e-ofertas).  NAO E MIGRACAO.
-- Suite do catalogo no FORMATO 2 (039a/039b/039c): ob_offers_luby_upsert v2, ob_offers_luby_disable com evento,
-- ob_cx_round_create congelando o formato 2, os CHECKs da tabela e do offer_snapshot, a regra do RF-03 e a v1
-- renomeada e fechada.
--
-- Como rodar: no envelope de md5 do README (execute_sql) ou colado no SQL Editor. Fixture SINTETICA (conta de teste
-- em li_senders, ofertas zzt39-*) e TERMINA SEMPRE EM `raise exception`: o placar sai na mensagem e tudo volta atras.
-- Nao remove linha nenhuma. Nenhuma chamada externa. "dry_run nao escreve" e conferido nas linhas DA FIXTURE (licao
-- da 030: contar tabela inteira da falso positivo com o motor escrevendo ao lado).
--
-- Recusa de RPC vem de `raise ... using errcode = '22023'` (constraint_name vazio): conferida pelo CODIGO no inicio
-- da mensagem. Recusa de CHECK: pelo NOME da constraint, com cada INSERT isolando o CHECK em teste (os CHECKs sao
-- avaliados em ordem de nome - um vizinho que tambem falhasse faria a asercao passar pelo motivo errado).
--
-- Review da 1.0 (039d): casos 25-30 - as variantes de ausencia que escapavam (M1), os falsos positivos (m5) e as 13
-- contraindicacoes gravadas, a ordem fixa de setores/mercados (m3), a lista fechada de mercados (m4), a trilha com
-- antes/depois e sem escrita para o service_role (m2), e o CHECK de cargos. O caso 09 passou a esperar os setores na
-- ordem da lista e o 23, os corpos da 039d.
-- =============================================================================
do $suite$
declare
  c_total constant int := 30;
  v_ok    int := 0;
  v_caso  text;
  v_got   text;
  v_j     jsonb;
  v_j2    jsonb;
  v_n     int;
  v_n2    int;
  v_txt   text;
  v_x     text;
  v_row   record;
  v_r1    uuid;
  v_r2    uuid;
  v_snap1 jsonb;
  v_snap2 jsonb;
  v_acc   text := 't-cx-suite-039-' || replace(gen_random_uuid()::text, '-', '');
  v_base  jsonb := $j${"id": "zzt39-a", "name": "Oferta 039", "resolve": "Resolve um problema de teste",
    "setores": ["software_produto", "seguros"], "porte_minimo": {"BR": 200, "US": 10},
    "cargos_decidem": ["CTO", "Head de Engenharia"], "cargos_influenciam": ["Tech lead"],
    "sinais": [{"texto": "COBOL no perfil", "onde": "perfil", "peso": "forte"},
               {"texto": "Vagas abertas na pagina de carreiras", "onde": "site", "peso": "medio"}],
    "contraindicacoes": ["A empresa vende fabrica de software (concorrente)"],
    "mercados": ["BR", "US"], "by": "suite-039"}$j$;
  -- RF-03: escritas como ausencia (devem ser recusadas) e escritas como algo que se ve (devem passar)
  c_ausentes constant text[] := array[
    'startup ou produto nascido na nuvem, sem sistema antigo',
    'stack só moderna (ex.: cloud nativa, microsserviços) sem sinal de legado',
    'empresa pequena sem área de TI própria', 'Sem legado', 'Nenhum sistema legado', 'nenhuma área de TI',
    'falta de orçamento', 'AUSÊNCIA DE área de TI', 'ausencia de TI', 'carece de time técnico',
    'carecem de dados', 'Não tem área de TI', 'NÃO TÊM TI', 'nao possui ERP', 'não possuem sistema',
    'não usa nuvem', 'não usam ERP', 'não há time de dados', 'não existe TI interna', 'não existem dados',
    'não conta com TI', 'não contam com TI', 'Company without an IT team', 'lack of budget', 'it lacks IT',
    'it does not have IT', 'they do not have IT', 'it doesn’t have IT', 'it doesn''t have IT', 'they don''t have IT'];
  c_vistas constant text[] := array[
    'semana de inovação aberta', 'semestre fiscal fechado', 'sempre contrata fábrica de software',
    'Assembleia geral anual', 'sistema crítico em COBOL', 'A empresa não é cliente', 'semelhante a um banco',
    'A empresa vende desenvolvimento de software sob demanda, outsourcing, staff augmentation, consultoria de TI ou fábrica de software (concorrente)',
    'A pessoa sinaliza que procura emprego (Open to Work, "em transição", "buscando nova oportunidade")',
    'Órgão público da administração direta, que contrata por licitação (prefeitura, secretaria, autarquia)',
    'Startup em estágio inicial, fundada nos últimos 5 anos, com produto nascido na nuvem',
    'A empresa vende plataforma ou produto de agentes de IA, chatbot ou RPA (fornece a mesma solução)',
    'A empresa é agência de recrutamento, staffing ou headhunting',
    'A empresa anunciou demissões ou congelamento de contratações na área de tecnologia'];
  -- corpos vivos = arquivo (039b/039c/039d), e a v1 renomeada = o corpo do 005
  c_md5 constant text[] := array[
    'ob_offers_luby_upsert:e35c7141971e2aec719b6bf926f9d199', 'ob_offers_luby_disable:9b10611384dd69ffbc8c848b1ae8b671',
    'ob_cx_round_create:dc2de37262bbdf9d6cecbb7b0c8f370d', 'ob_cx_setores:f17c8600299e5bd2f433d966ce6d479b',
    'ob_offers_luby_porte_ok:b6fc9bd344e176a502eb3c31edb68b46', 'ob_offers_luby_sinais_ok:0219a4ed33c7e66051feda9f5a1c4213',
    'ob_offers_luby_ausencia:eba59273dd2fd08e731ad67b8040d207', 'ob_cx_mercados:b0ef0c6557beb51e272ed89edb79f8f1',
    'ob_offers_luby_mercados_ok:896f6dcb26150d9726a50be07a89d461',
    'ob_offers_luby_upsert_v1_obsoleta:8652da1364cfff6fdbe2b34517453ec5'];
  -- M1 (039d): as variantes de superficie que o review achou passando, e outras da mesma familia
  c_ausentes_2 constant text[] := array[
    'A empresa não utiliza nuvem', 'Faltam sinais de legado', 'Sinal de legado ausente', 'Ausência: TI própria',
    'Inexistência de TI interna', 'Não dispõe de área de TI', 'Empresa desprovida de TI', 'Nunca teve TI própria',
    'Ainda não migrou para a nuvem', 'Lacking an IT team', 'Missing IT team', 'Company with no IT team',
    'Has no IT department', 'Not using cloud', 'Does not use mainframe', 'There is no IT team', 'It doesn''t use cloud',
    'Carente de TI', 'A empresa não opera ERP próprio', 'Absence of IT staff', 'EMPRESA SEM TI'];
  -- M1 + m5: o que se ve e NAO pode ser recusado (a contracao "no", "sem fins lucrativos", a sigla SEM, a marca, no-code)
  c_vistas_2 constant text[] := array[
    'A empresa atua no varejo', 'No setor público, contrata por licitação', 'The company has notified layoffs',
    'Absenteeism program vendor', 'Organização sem fins lucrativos (ONG)', 'A empresa não tem fins lucrativos',
    'Agência de marketing digital (SEM, SEO e mídia paga)', 'A empresa é cliente da Sem Parar',
    'A empresa vende soluções sem código'];
begin
  -- ============================ helpers (pg_temp: somem no rollback) ============================
  -- RPC: 'OK' ou 'SQLSTATE|mensagem'
  create function pg_temp._t39_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  -- CHECK: 'OK' ou 'SQLSTATE|constraint'
  create function pg_temp._t39_chk(p_sql text) returns text
  language plpgsql as $f$
  declare s text; c text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, c = constraint_name;
    return s || '|' || coalesce(c, '');
  end $f$;

  create function pg_temp._t39_expect(p_caso text, p_got text, p_codigo text) returns void
  language plpgsql as $f$
  begin
    if p_got = 'OK' then
      raise exception 'FALHOU %: esperava a recusa % e a chamada PASSOU', p_caso, p_codigo;
    end if;
    if p_got not like '22023|' || p_codigo || ':%' then
      raise exception 'FALHOU %: esperava 22023 %, veio %', p_caso, p_codigo, p_got;
    end if;
  end $f$;

  create function pg_temp._t39_arr(j jsonb) returns text[]
  language sql immutable as $f$
    select case when jsonb_typeof(j) = 'array'
                then array(select x from jsonb_array_elements_text(j) with ordinality t(x, o) order by o) end
  $f$;

  -- chama o upsert v2 a partir de um objeto (chave ausente = parametro nulo)
  create function pg_temp._t39_up(p jsonb, p_dry boolean) returns jsonb
  language sql as $f$
    select public.ob_offers_luby_upsert(
      p ->> 'id', p ->> 'name', p ->> 'resolve', pg_temp._t39_arr(p -> 'setores'), p -> 'porte_minimo',
      pg_temp._t39_arr(p -> 'cargos_decidem'), pg_temp._t39_arr(p -> 'cargos_influenciam'), p -> 'sinais',
      pg_temp._t39_arr(p -> 'contraindicacoes'), pg_temp._t39_arr(p -> 'mercados'), p ->> 'by', p_dry)
  $f$;

  create function pg_temp._t39_tup(p jsonb, p_dry boolean) returns text
  language sql as $f$
    select pg_temp._t39_try(format('select pg_temp._t39_up(%L::jsonb, %L::boolean)', p, p_dry))
  $f$;

  create function pg_temp._t39_ev(p_id text) returns int
  language sql as $f$ select count(*)::int from public.ob_offers_luby_events where offer_id = p_id $f$;

  -- ============================ fixture ============================
  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (v_acc, '[TESTE] cx 039', 'br', true);

  -- ============================ 01 obrigatorios ============================
  v_caso := '01 oferta_incompleta lista TODOS os que faltam (inclusive o autor); porte e influenciadores podem faltar';
  v_got := pg_temp._t39_tup('{}'::jsonb, false);
  if v_got <> '22023|oferta_incompleta: faltam id, name, resolve, setores, cargos_decidem, sinais, contraindicacoes, mercados, autor' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_got := pg_temp._t39_tup(v_base || '{"by": "   "}', false);
  if v_got <> '22023|oferta_incompleta: faltam autor' then raise exception 'FALHOU % (autor): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"setores": [], "sinais": []}', false);
  if v_got <> '22023|oferta_incompleta: faltam setores, sinais' then raise exception 'FALHOU % (vazios): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"sinais": null}', false);
  if v_got <> '22023|oferta_incompleta: faltam sinais' then raise exception 'FALHOU % (sinais null): %', v_caso, v_got; end if;
  v_j := pg_temp._t39_up(v_base - 'porte_minimo' - 'cargos_influenciam', true);
  if v_j -> 'oferta' -> 'porte_minimo' <> '{}'::jsonb or v_j -> 'oferta' -> 'cargos_influenciam' <> '[]'::jsonb then
    raise exception 'FALHOU % (nulos viram vazio): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 02 oferta_invalida ============================
  v_caso := '02 item em branco, id fora do padrao, nome longo e item repetido (sem diferenca de caixa) sao recusados';
  v_got := pg_temp._t39_tup(v_base || '{"setores": ["seguros", " "]}', false);
  if v_got <> '22023|oferta_invalida: ha item em branco em setores' then raise exception 'FALHOU % (branco): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"cargos_influenciam": ["", "x"], "mercados": ["BR", " "]}', false);
  if v_got <> '22023|oferta_invalida: ha item em branco em cargos_influenciam, mercados' then
    raise exception 'FALHOU % (brancos): %', v_caso, v_got;
  end if;
  perform pg_temp._t39_expect(v_caso || ' (id)', pg_temp._t39_tup(v_base || '{"id": "Oferta 039"}', false), 'oferta_invalida');
  perform pg_temp._t39_expect(v_caso || ' (nome)',
    pg_temp._t39_tup(v_base || jsonb_build_object('name', repeat('n', 121)), false), 'oferta_invalida');
  v_got := pg_temp._t39_tup(v_base || '{"setores": ["seguros", " Seguros "]}', false);
  if v_got not like '22023|oferta_invalida: ha item repetido em setores ("seguros")' then raise exception 'FALHOU % (rep setor): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"contraindicacoes": ["A empresa vende X", "a empresa vende x"]}', false);
  if v_got not like '22023|oferta_invalida: ha item repetido em contraindicacoes%' then raise exception 'FALHOU % (rep contra): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"sinais": [{"texto": "X", "onde": "perfil", "peso": "forte"}, {"texto": "x", "onde": "site", "peso": "medio"}]}', false);
  if v_got not like '22023|oferta_invalida: ha sinal repetido%' then raise exception 'FALHOU % (rep sinal): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 03 setores ============================
  v_caso := '03 setor fora da lista fechada: a recusa diz quais e qual e a lista; a lista e a da proposta (16)';
  v_got := pg_temp._t39_tup(v_base || '{"setores": ["bancos", "seguros", "Fintech"]}', false);
  perform pg_temp._t39_expect(v_caso, v_got, 'setor_fora_da_lista');
  if v_got not like '22023|setor_fora_da_lista: bancos, fintech nao %'
     or v_got not like '%A lista: ' || array_to_string(public.ob_cx_setores(), ', ') then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  if public.ob_cx_setores() <> array['servicos_financeiros', 'seguros', 'saude', 'automotivo', 'agronegocio',
       'energia_utilities', 'governo', 'logistica', 'telecomunicacoes', 'varejo', 'industria', 'educacao',
       'software_produto', 'servicos_de_ti', 'consultoria', 'outro'] then
    raise exception 'FALHOU % (lista): %', v_caso, public.ob_cx_setores();
  end if;
  v_ok := v_ok + 1;

  -- ============================ 04 mercados ============================
  v_caso := '04 mercado que nao e codigo de 2 letras e recusado; caixa e espaco sao normalizados (br -> BR)';
  v_got := pg_temp._t39_tup(v_base || '{"mercados": ["BRA", "U1"], "porte_minimo": {}}', false);
  if v_got <> '22023|mercado_invalido: "BRA", "U1" nao e codigo de pais de 2 letras (ex.: BR, US)' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_j := pg_temp._t39_up(v_base || '{"mercados": ["br", " us "], "porte_minimo": {"br": 200, "Us ": 10}}', true);
  if v_j -> 'oferta' -> 'mercados' <> '["BR", "US"]'::jsonb or v_j -> 'oferta' -> 'porte_minimo' <> '{"BR": 200, "US": 10}'::jsonb then
    raise exception 'FALHOU % (normalizar): %', v_caso, v_j -> 'oferta';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 05 porte por mercado ============================
  v_caso := '05 porte minimo por mercado: chave so de mercado da oferta, inteiro 0..10M, objeto, sem chave repetida';
  v_got := pg_temp._t39_tup(v_base || '{"porte_minimo": {"BR": 200, "CA": 5}}', false);
  if v_got not like '22023|porte_invalido: o porte minimo tem o mercado "CA", que nao esta nos mercados da oferta (BR, US)' then
    raise exception 'FALHOU % (CA): %', v_caso, v_got;
  end if;
  foreach v_x in array array['{"US": 10.5}', '{"US": -1}', '{"US": "dez"}', '{"US": 10000001}', '{"US": true}', '{"US": null}'] loop
    v_got := pg_temp._t39_tup(v_base || jsonb_build_object('porte_minimo', v_x::jsonb), false);
    if v_got not like '22023|porte_invalido: o porte minimo de "US" tem de ser um numero inteiro%' then
      raise exception 'FALHOU % (%): %', v_caso, v_x, v_got;
    end if;
  end loop;
  v_got := pg_temp._t39_tup(v_base || '{"porte_minimo": [10]}', false);
  if v_got not like '22023|porte_invalido: o porte minimo e um objeto%' then raise exception 'FALHOU % (array): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"porte_minimo": {"us": 10, "US": 20}}', false);
  if v_got not like '22023|porte_invalido: o mercado "US" aparece duas vezes%' then raise exception 'FALHOU % (dup): %', v_caso, v_got; end if;
  v_j := pg_temp._t39_up(v_base || '{"porte_minimo": {"US": 1e2, "BR": 0}}', true);
  v_j2 := pg_temp._t39_up(v_base || '{"porte_minimo": null}', true);
  if v_j -> 'oferta' -> 'porte_minimo' <> '{"BR": 0, "US": 100}'::jsonb or v_j2 -> 'oferta' -> 'porte_minimo' <> '{}'::jsonb then
    raise exception 'FALHOU % (aceitos): % / %', v_caso, v_j -> 'oferta' -> 'porte_minimo', v_j2 -> 'oferta' -> 'porte_minimo';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 06 sinais ============================
  v_caso := '06 sinal: lista de {texto, onde, peso}, sem chave extra; onde perfil|empresa|site, peso forte|medio';
  v_got := pg_temp._t39_tup(v_base || '{"sinais": {"texto": "x"}}', false);
  if v_got not like '22023|sinal_invalido: sinais e uma lista%' then raise exception 'FALHOU % (objeto): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"sinais": ["x"]}', false);
  if v_got not like '22023|sinal_invalido: o sinal 1 nao e um objeto%' then raise exception 'FALHOU % (texto solto): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"sinais": [{"texto": "x", "onde": "perfil", "peso": "forte", "fonte": "y"}]}', false);
  if v_got not like '22023|sinal_invalido: o sinal 1 tem chave a mais (fonte)%' then raise exception 'FALHOU % (chave): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"sinais": [{"onde": "perfil", "peso": "forte"}]}', false);
  if v_got not like '22023|sinal_invalido: o sinal 1 esta sem texto' then raise exception 'FALHOU % (sem texto): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"sinais": [{"texto": "  ", "onde": "perfil", "peso": "forte"}]}', false);
  if v_got not like '22023|sinal_invalido: o sinal 1 esta sem texto' then raise exception 'FALHOU % (texto branco): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"sinais": [{"texto": "x", "onde": "linkedin", "peso": "forte"}]}', false);
  if v_got not like '22023|sinal_invalido: o sinal 1 tem onde "linkedin"%' then raise exception 'FALHOU % (onde): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"sinais": [{"texto": "x", "onde": "perfil", "peso": "fraco"}]}', false);
  if v_got not like '22023|sinal_invalido: o sinal 1 tem peso "fraco"%' then raise exception 'FALHOU % (peso): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_tup(v_base || '{"sinais": [{"texto": "x", "onde": "perfil", "peso": "forte"}, {"texto": "y", "onde": "site"}]}', false);
  if v_got not like '22023|sinal_invalido: o sinal 2 tem peso (nada)%' then raise exception 'FALHOU % (sem peso): %', v_caso, v_got; end if;
  v_j := pg_temp._t39_up(v_base || '{"sinais": [{"texto": " x ", "onde": " Perfil ", "peso": "Médio"}, {"texto": "y", "onde": "EMPRESA", "peso": "FORTE"}]}', true);
  if v_j -> 'oferta' -> 'sinais' <> '[{"texto": "x", "onde": "perfil", "peso": "medio"}, {"texto": "y", "onde": "empresa", "peso": "forte"}]'::jsonb then
    raise exception 'FALHOU % (normalizar): %', v_caso, v_j -> 'oferta' -> 'sinais';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 07 RF-03 ============================
  v_caso := '07 RF-03: contraindicacao escrita como ausencia e recusada (30 formas), a que se ve passa (14, inclusive as da proposta)';
  foreach v_x in array c_ausentes loop
    if public.ob_offers_luby_ausencia(array[v_x]) is distinct from v_x then
      raise exception 'FALHOU %: nao pegou "%"', v_caso, v_x;
    end if;
  end loop;
  foreach v_x in array c_vistas loop
    if public.ob_offers_luby_ausencia(array[v_x]) is not null then
      raise exception 'FALHOU %: falso positivo em "%"', v_caso, v_x;
    end if;
  end loop;
  if public.ob_offers_luby_ausencia(c_vistas) is not null
     or public.ob_offers_luby_ausencia(array['A empresa vende X', 'Nenhum ERP', 'sem TI']) <> 'Nenhum ERP' then
    raise exception 'FALHOU % (lista / primeiro item): %', v_caso, public.ob_offers_luby_ausencia(array['A empresa vende X', 'Nenhum ERP', 'sem TI']);
  end if;
  v_got := pg_temp._t39_tup(v_base || '{"contraindicacoes": ["A empresa vende X", "empresa pequena sem área de TI própria"]}', false);
  if v_got not like '22023|contraindicacao_como_ausencia: "empresa pequena sem área de TI própria" descreve o que FALTA%' then
    raise exception 'FALHOU % (upsert): %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 08 dry_run padrao ============================
  v_caso := '08 dry_run e o DEFAULT: responde criada/version 1/9 campos, e nao escreve nem a oferta nem o evento';
  v_j := public.ob_offers_luby_upsert('zzt39-a', 'Oferta 039', 'Resolve um problema de teste', array['seguros'],
                                      '{"BR": 200}'::jsonb, array['CTO'], null,
                                      '[{"texto": "x", "onde": "perfil", "peso": "forte"}]'::jsonb,
                                      array['A empresa vende X'], array['BR'], 'suite-039');
  if (v_j ->> 'dry_run')::boolean is not true or v_j ->> 'acao' <> 'criada' or (v_j ->> 'version')::int <> 1
     or jsonb_array_length(v_j -> 'campos_mudados') <> 9 or v_j ? 'formato_anterior' and v_j -> 'formato_anterior' <> 'null'::jsonb
     or (select count(*) from public.ob_offers_luby where id = 'zzt39-a') <> 0 or pg_temp._t39_ev('zzt39-a') <> 0 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 09 criar ============================
  v_caso := '09 criar de verdade: formato 2 normalizado, formato 1 vazio, version 1, e UM evento criada com os 9 campos';
  v_j := pg_temp._t39_up(v_base || '{"setores": [" Software_Produto ", "SEGUROS"], "mercados": ["br", "us"],
                                     "porte_minimo": {"br": 200, "us": 10.0}, "cargos_decidem": [" CTO ", "Head de Engenharia"]}', false);
  select * into v_row from public.ob_offers_luby where id = 'zzt39-a';
  if v_j ->> 'acao' <> 'criada' or v_row.version <> 1 or not v_row.active
     or v_row.setores <> array['seguros', 'software_produto'] or v_row.mercados <> array['BR', 'US']
     or v_row.porte_minimo::text <> '{"BR": 200, "US": 10}' or v_row.cargos_decidem <> array['CTO', 'Head de Engenharia']
     or v_row.cargos_influenciam <> array['Tech lead'] or v_row.sinais_v2 <> v_base -> 'sinais'
     or v_row.contraindicacoes <> array['A empresa vende fabrica de software (concorrente)']
     or v_row.para_quem is not null or v_row.sinais is not null
     or v_row.created_by <> 'suite-039' or v_row.updated_by <> 'suite-039' then
    raise exception 'FALHOU %: % / %', v_caso, v_j, row_to_json(v_row);
  end if;
  select count(*) into v_n from public.ob_offers_luby_events
   where offer_id = 'zzt39-a' and version = 1 and acao = 'criada' and actor = 'suite-039'
     and campos_mudados = array['name','resolve','setores','porte_minimo','cargos_decidem','cargos_influenciam',
                                'sinais','contraindicacoes','mercados'];
  if v_n <> 1 or pg_temp._t39_ev('zzt39-a') <> 1 then
    raise exception 'FALHOU %: eventos = % (certos %)', v_caso, pg_temp._t39_ev('zzt39-a'), v_n;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 10 sem_mudanca ============================
  v_caso := '10 regravar o mesmo conteudo (porte em outra ordem e 10.0): sem_mudanca, version 1, NENHUM evento';
  v_j := pg_temp._t39_up(v_base || '{"porte_minimo": {"US": 10.0, "BR": 200}}', false);
  if v_j ->> 'acao' <> 'sem_mudanca' or (v_j ->> 'version')::int <> 1 or v_j -> 'campos_mudados' <> '[]'::jsonb
     or (v_j ->> 'formato_anterior')::int <> 2 or (select version from public.ob_offers_luby where id = 'zzt39-a') <> 1
     or pg_temp._t39_ev('zzt39-a') <> 1 then
    raise exception 'FALHOU %: % eventos=%', v_caso, v_j, pg_temp._t39_ev('zzt39-a');
  end if;
  v_ok := v_ok + 1;

  -- ============================ 11 editada ============================
  v_caso := '11 editar: editada, version 2, so os campos mudados (o nome publico de sinais_v2 e sinais), e o evento';
  v_base := v_base || '{"resolve": "Resolve outra coisa", "sinais": [{"texto": "Delphi no perfil", "onde": "perfil", "peso": "forte"}]}';
  v_j := pg_temp._t39_up(v_base, false);
  if v_j ->> 'acao' <> 'editada' or (v_j ->> 'version')::int <> 2 or (v_j ->> 'version_anterior')::int <> 1
     or v_j -> 'campos_mudados' <> '["resolve", "sinais"]'::jsonb
     or (select version from public.ob_offers_luby where id = 'zzt39-a') <> 2 or pg_temp._t39_ev('zzt39-a') <> 2
     or not exists (select 1 from public.ob_offers_luby_events where offer_id = 'zzt39-a' and version = 2
                       and acao = 'editada' and campos_mudados = array['resolve', 'sinais'] and actor = 'suite-039') then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 12 disable ============================
  v_caso := '12 desativar: exige autor; dry_run nao escreve; de verdade grava o evento; repetir e ja_desativada sem evento';
  perform pg_temp._t39_expect(v_caso, pg_temp._t39_try($s$select public.ob_offers_luby_disable('zzt39-a', null, false)$s$), 'autor_obrigatorio');
  perform pg_temp._t39_expect(v_caso, pg_temp._t39_try($s$select public.ob_offers_luby_disable('zzt39-a', '  ', true)$s$), 'autor_obrigatorio');
  perform pg_temp._t39_expect(v_caso, pg_temp._t39_try($s$select public.ob_offers_luby_disable('zzt39-a', 'suite-039', null)$s$), 'dry_run_nulo');
  perform pg_temp._t39_expect(v_caso, pg_temp._t39_try($s$select public.ob_offers_luby_disable('zzt39-nao-existe', 'suite-039', false)$s$), 'oferta_inexistente');
  v_j := public.ob_offers_luby_disable('zzt39-a', 'suite-039');
  if v_j ->> 'acao' <> 'desativada' or (select active from public.ob_offers_luby where id = 'zzt39-a') is not true
     or pg_temp._t39_ev('zzt39-a') <> 2 then
    raise exception 'FALHOU % (dry_run): %', v_caso, v_j;
  end if;
  v_j := public.ob_offers_luby_disable('zzt39-a', 'suite-039-off', false);
  select * into v_row from public.ob_offers_luby where id = 'zzt39-a';
  if v_j ->> 'acao' <> 'desativada' or v_row.active or v_row.disabled_at is null or v_row.updated_by <> 'suite-039-off'
     or pg_temp._t39_ev('zzt39-a') <> 3
     or not exists (select 1 from public.ob_offers_luby_events where offer_id = 'zzt39-a' and acao = 'desativada'
                       and version = 2 and campos_mudados = '{}' and actor = 'suite-039-off') then
    raise exception 'FALHOU %: % / %', v_caso, v_j, row_to_json(v_row);
  end if;
  v_j := public.ob_offers_luby_disable('zzt39-a', 'suite-039', false);
  if v_j ->> 'acao' <> 'ja_desativada' or pg_temp._t39_ev('zzt39-a') <> 3 then
    raise exception 'FALHOU % (repetir): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 13 reativada ============================
  v_caso := '13 regravar oferta desativada SEM mudanca: reativada, version continua 2, e grava o evento reativada';
  v_j := pg_temp._t39_up(v_base, false);
  select * into v_row from public.ob_offers_luby where id = 'zzt39-a';
  if v_j ->> 'acao' <> 'reativada' or (v_j ->> 'version')::int <> 2 or v_j -> 'campos_mudados' <> '[]'::jsonb
     or not v_row.active or v_row.disabled_at is not null or v_row.version <> 2 or pg_temp._t39_ev('zzt39-a') <> 4
     or not exists (select 1 from public.ob_offers_luby_events where offer_id = 'zzt39-a' and acao = 'reativada'
                       and version = 2 and campos_mudados = '{}') then
    raise exception 'FALHOU %: % / %', v_caso, v_j, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  -- ============================ 14 formato 1 nao congela ============================
  v_caso := '14 rodada sobre oferta ainda no formato 1 NAO nasce (oferta_formato_antigo com o que falta), nem simulada';
  insert into public.ob_offers_luby (id, name, resolve, para_quem, sinais, contraindicacoes, created_by)
  values ('zzt39-f1', 'Oferta antiga 039', 'resolve antigo', 'para quem antigo', array['sinal antigo'],
          array['startup sem legado', 'A empresa vende X'], 'suite-039');
  foreach v_x in array array['true', 'false'] loop
    v_got := pg_temp._t39_try(format('select public.ob_cx_round_create(%L, %L, %L, null, %L, null, %s)',
                                     v_acc, 'zzt39-f1', 'pt-BR', 'suite-039', v_x));
    if v_got <> '22023|oferta_formato_antigo: a oferta "Oferta antiga 039" ainda esta no formato antigo; faltam setores, porte_minimo, cargos_decidem, cargos_influenciam, sinais, mercados. Regrave-a pelo cadastro de ofertas (ob_offers_luby_upsert)' then
      raise exception 'FALHOU % (dry_run=%): %', v_caso, v_x, v_got;
    end if;
  end loop;
  if exists (select 1 from public.ob_cx_rounds where unipile_account_id = v_acc) then
    raise exception 'FALHOU %: nasceu rodada', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 15 converter o formato 1 ============================
  v_caso := '15 converter o formato 1: a ausencia antiga e recusada; reescrita, vira formato 2 (editada, version 2) e o formato 1 fica como historico';
  v_got := pg_temp._t39_tup(v_base || '{"id": "zzt39-f1", "name": "Oferta antiga 039", "resolve": "resolve antigo",
                                        "contraindicacoes": ["startup sem legado", "A empresa vende X"]}', false);
  perform pg_temp._t39_expect(v_caso, v_got, 'contraindicacao_como_ausencia');
  v_j := pg_temp._t39_up(v_base || '{"id": "zzt39-f1", "name": "Oferta antiga 039", "resolve": "resolve antigo",
                                     "contraindicacoes": ["Startup fundada nos ultimos 5 anos", "A empresa vende X"]}', false);
  select * into v_row from public.ob_offers_luby where id = 'zzt39-f1';
  if v_j ->> 'acao' <> 'editada' or (v_j ->> 'formato_anterior')::int <> 1 or (v_j ->> 'version')::int <> 2
     or v_j -> 'campos_mudados' <> '["setores", "porte_minimo", "cargos_decidem", "cargos_influenciam", "sinais", "contraindicacoes", "mercados"]'::jsonb
     or v_row.para_quem <> 'para quem antigo' or v_row.sinais <> array['sinal antigo'] or v_row.setores is null
     or pg_temp._t39_ev('zzt39-f1') <> 1 then
    raise exception 'FALHOU %: % / %', v_caso, v_j, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  -- ============================ 16 CHECKs da tabela ============================
  v_caso := '16 CHECKs do formato 2 na tabela (cada um isolado): ausencia, completo, algum formato, setor, mercado, porte, sinais';
  v_txt := 'insert into public.ob_offers_luby (id, name, resolve, setores, porte_minimo, cargos_decidem, cargos_influenciam, '
        || 'sinais_v2, contraindicacoes, mercados) values (%L, ''n'', ''r'', %L, %L, ''{CTO}'', ''{}'', %L, %L, %L)';
  v_got := pg_temp._t39_chk(format(v_txt, 'zzt39-c1', '{seguros}', '{"BR":1}', '[{"texto":"x","onde":"perfil","peso":"forte"}]', '{"empresa sem TI"}', '{BR}'));
  if v_got <> '23514|ob_offers_luby_contra_ausencia_check' then raise exception 'FALHOU % (ausencia): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_chk(format(v_txt, 'zzt39-c2', '{bancos}', '{"BR":1}', '[{"texto":"x","onde":"perfil","peso":"forte"}]', '{c}', '{BR}'));
  if v_got <> '23514|ob_offers_luby_setores_check' then raise exception 'FALHOU % (setor): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_chk(format(v_txt, 'zzt39-c3', '{seguros}', '{}', '[{"texto":"x","onde":"perfil","peso":"forte"}]', '{c}', '{br}'));
  if v_got <> '23514|ob_offers_luby_mercados_check' then raise exception 'FALHOU % (mercado): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_chk(format(v_txt, 'zzt39-c4', '{seguros}', '{"CA":1}', '[{"texto":"x","onde":"perfil","peso":"forte"}]', '{c}', '{BR}'));
  if v_got <> '23514|ob_offers_luby_porte_check' then raise exception 'FALHOU % (porte): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_chk(format(v_txt, 'zzt39-c5', '{seguros}', '{"BR":1}', '[{"texto":"x"}]', '{c}', '{BR}'));
  if v_got <> '23514|ob_offers_luby_sinais_v2_check' then raise exception 'FALHOU % (sinais): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_chk($s$insert into public.ob_offers_luby (id, name, resolve, setores, contraindicacoes)
                               values ('zzt39-c6', 'n', 'r', '{seguros}', '{c}')$s$);
  if v_got <> '23514|ob_offers_luby_formato2_completo_check' then raise exception 'FALHOU % (completo): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_chk($s$insert into public.ob_offers_luby (id, name, resolve, contraindicacoes)
                               values ('zzt39-c7', 'n', 'r', '{c}')$s$);
  if v_got <> '23514|ob_offers_luby_algum_formato_check' then raise exception 'FALHOU % (algum formato): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_chk(format(v_txt, 'zzt39-c8', '{seguros}', '{"BR":1}', '[{"texto":"x","onde":"perfil","peso":"forte"}]', '{c}', '{BR}'));
  if v_got <> 'OK' then raise exception 'FALHOU % (controle valido): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 17 CHECK do offer_snapshot ============================
  v_caso := '17 CHECK do offer_snapshot: formato 1 (sem a chave) e formato 2 completo entram; 2 incompleto, 3 e 1 sem campo nao';
  v_snap2 := jsonb_build_object('formato', 2, 'id', 'zzt39-a', 'name', 'n', 'resolve', 'r', 'setores', '["seguros"]'::jsonb,
               'porte_minimo', '{}'::jsonb, 'cargos_decidem', '["CTO"]'::jsonb, 'cargos_influenciam', '[]'::jsonb,
               'sinais', '[{"texto": "x", "onde": "perfil", "peso": "forte"}]'::jsonb, 'contraindicacoes', '["c"]'::jsonb,
               'mercados', '["BR"]'::jsonb, 'version', 1);
  v_snap1 := jsonb_build_object('id', 'zzt39-a', 'name', 'n', 'resolve', 'r', 'para_quem', 'p', 'sinais', '["s"]'::jsonb,
               'contraindicacoes', '["c"]'::jsonb, 'version', 1);
  v_txt := 'insert into public.ob_cx_rounds (id, unipile_account_id, offer_id, offer_snapshot, language, batch_label, created_by) '
        || 'values (gen_random_uuid(), %L, ''zzt39-a'', %L, ''pt-BR'', %L, ''suite-039'')';
  if pg_temp._t39_chk(format(v_txt, v_acc, v_snap1, 'zzt39-lote-1')) <> 'OK'
     or pg_temp._t39_chk(format(v_txt, v_acc, v_snap2, 'zzt39-lote-2')) <> 'OK' then
    raise exception 'FALHOU % (validos): % / %', v_caso, pg_temp._t39_chk(format(v_txt, v_acc, v_snap1, 'zzt39-lote-1b')),
      pg_temp._t39_chk(format(v_txt, v_acc, v_snap2, 'zzt39-lote-2b'));
  end if;
  foreach v_x in array array['mercados', 'porte_minimo', 'cargos_influenciam', 'sinais'] loop
    v_got := pg_temp._t39_chk(format(v_txt, v_acc, v_snap2 - v_x, 'zzt39-lote-x-' || replace(v_x, '_', '-')));
    if v_got <> '23514|ob_cx_rounds_offer_snapshot_check' then raise exception 'FALHOU % (sem %): %', v_caso, v_x, v_got; end if;
  end loop;
  foreach v_j in array array[v_snap2 || '{"formato": 3}', v_snap2 || '{"formato": "2"}', v_snap2 || '{"setores": []}',
                             v_snap2 || '{"porte_minimo": []}', v_snap2 || '{"id": "outra"}', v_snap1 - 'para_quem'] loop
    v_got := pg_temp._t39_chk(format(v_txt, v_acc, v_j, 'zzt39-lote-y-' || md5(v_j::text)));
    if v_got <> '23514|ob_cx_rounds_offer_snapshot_check' then raise exception 'FALHOU % (%): %', v_caso, v_j, v_got; end if;
  end loop;
  v_ok := v_ok + 1;

  -- ============================ 18 round_create congela o formato 2 ============================
  v_caso := '18 rodada nova: dry_run nao escreve; gravando, o snapshot e o formato 2 da linha (sinais = sinais_v2, sem para_quem)';
  select count(*) into v_n from public.ob_cx_rounds where unipile_account_id = v_acc;
  select count(*) into v_n2 from public.ob_cx_events e join public.ob_cx_rounds r on r.id = e.round_id where r.unipile_account_id = v_acc;
  v_j := public.ob_cx_round_create(v_acc, 'zzt39-a', 'pt-BR', null, 'suite-039');
  if (v_j ->> 'dry_run')::boolean is not true or v_j ->> 'round_id' is not null
     or (select count(*) from public.ob_cx_rounds where unipile_account_id = v_acc) <> v_n then
    raise exception 'FALHOU % (dry_run): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_round_create(v_acc, 'zzt39-a', 'pt-BR', null, 'suite-039', null, false);
  v_r1 := (v_j ->> 'round_id')::uuid;
  select * into v_row from public.ob_offers_luby where id = 'zzt39-a';
  select offer_snapshot into v_snap1 from public.ob_cx_rounds where id = v_r1;
  if v_snap1 -> 'formato' <> '2'::jsonb
     or (select array_agg(k order by k collate "C") from jsonb_object_keys(v_snap1) k)
        <> array['cargos_decidem','cargos_influenciam','congelada_em','contraindicacoes','formato','id','mercados',
                 'name','porte_minimo','resolve','setores','sinais','version']
     or v_snap1 -> 'sinais' <> v_row.sinais_v2 or v_snap1 -> 'setores' <> to_jsonb(v_row.setores)
     or v_snap1 -> 'porte_minimo' <> v_row.porte_minimo or v_snap1 -> 'cargos_decidem' <> to_jsonb(v_row.cargos_decidem)
     or v_snap1 -> 'cargos_influenciam' <> to_jsonb(v_row.cargos_influenciam)
     or v_snap1 -> 'contraindicacoes' <> to_jsonb(v_row.contraindicacoes) or v_snap1 -> 'mercados' <> to_jsonb(v_row.mercados)
     or v_snap1 ->> 'name' <> v_row.name or v_snap1 ->> 'resolve' <> v_row.resolve or (v_snap1 ->> 'version')::int <> 2
     or (select count(*) from public.ob_cx_events where round_id = v_r1 and event_type = 'rodada_criada'
          and (data ->> 'oferta_versao')::int = 2) <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_snap1;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 19 RF-06 ============================
  v_caso := '19 RF-06: editar a oferta depois NAO muda a rodada criada; a rodada seguinte nasce com a versao nova';
  v_j := pg_temp._t39_up(v_base || '{"cargos_influenciam": ["Tech lead", "Arquiteto de software"]}', false);
  v_j2 := public.ob_cx_round_create(v_acc, 'zzt39-a', 'pt-BR', null, 'suite-039', null, false);
  v_r2 := (v_j2 ->> 'round_id')::uuid;
  if (select offer_snapshot from public.ob_cx_rounds where id = v_r1) <> v_snap1
     or (v_j ->> 'version')::int <> 3 or v_j -> 'campos_mudados' <> '["cargos_influenciam"]'::jsonb
     or (select (offer_snapshot ->> 'version')::int from public.ob_cx_rounds where id = v_r2) <> 3
     or (select offer_snapshot -> 'cargos_influenciam' from public.ob_cx_rounds where id = v_r2) <> '["Tech lead", "Arquiteto de software"]'::jsonb then
    raise exception 'FALHOU %: % / %', v_caso, v_j, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 20 os leitores do snapshot ============================
  v_caso := '20 a view de acompanhamento le a rodada do formato 2 (nome e versao da oferta)';
  select * into v_row from public.ob_cx_round_status where round_id = v_r2;
  if v_row.oferta <> 'Oferta 039' or v_row.oferta_versao <> 3 or v_row.phase <> 'criada' or v_row.conta <> '[TESTE] cx 039' then
    raise exception 'FALHOU %: %', v_caso, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  -- ============================ 21 nenhuma rodada antiga ficou invalida ============================
  v_caso := '21 nenhuma linha de ob_cx_rounds viola o CHECK novo (as rodadas antigas, formato 1, seguem validas)';
  select substring(pg_get_constraintdef(c.oid) from '^CHECK \((.*)\)$'), c.convalidated::text into v_txt, v_x
    from pg_constraint c where c.conrelid = 'public.ob_cx_rounds'::regclass and c.conname = 'ob_cx_rounds_offer_snapshot_check';
  execute format('select count(*) from public.ob_cx_rounds where not (%s)', v_txt) into v_n;
  select count(*) into v_n2 from public.ob_cx_rounds where not (offer_snapshot ? 'formato') and unipile_account_id <> v_acc;
  if v_n <> 0 or v_x <> 'true' or v_n2 < 6 then
    raise exception 'FALHOU %: violam=% validada=% formato1_reais=%', v_caso, v_n, v_x, v_n2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 22 a v1 ============================
  v_caso := '22 a v1 saiu por rename: a assinatura antiga nao existe, a obsoleta esta fechada para TODOS os papeis';
  if to_regprocedure('public.ob_offers_luby_upsert(text, text, text, text, text[], text[], text, boolean)') is not null
     or (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
          where n.nspname = 'public' and p.proname = 'ob_offers_luby_upsert') <> 1
     or exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'ob_offers_luby_upsert_v1_obsoleta'
                   and (has_function_privilege('anon', p.oid, 'EXECUTE') or has_function_privilege('authenticated', p.oid, 'EXECUTE')
                        or has_function_privilege('service_role', p.oid, 'EXECUTE')
                        or not exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%')))
     or not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                     where n.nspname = 'public' and p.proname = 'ob_offers_luby_upsert_v1_obsoleta') then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 23 blindagem e corpos ============================
  v_caso := '23 as 3 RPCs, os 5 validadores e a lista de mercados: corpo = arquivo, search_path fixo, EXECUTE so service_role, RPCs SECURITY DEFINER com p_dry_run DEFAULT true por ultimo';
  foreach v_x in array c_md5 loop
    select count(*) into v_n from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = split_part(v_x, ':', 1) and md5(p.prosrc) = split_part(v_x, ':', 2);
    if v_n <> 1 then raise exception 'FALHOU %: corpo de % diferente do arquivo', v_caso, split_part(v_x, ':', 1); end if;
  end loop;
  select count(*) into v_n from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('ob_offers_luby_upsert', 'ob_offers_luby_disable', 'ob_cx_round_create', 'ob_cx_setores',
                       'ob_offers_luby_porte_ok', 'ob_offers_luby_sinais_ok', 'ob_offers_luby_ausencia',
                       'ob_cx_mercados', 'ob_offers_luby_mercados_ok')
     and exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%')
     and has_function_privilege('service_role', p.oid, 'EXECUTE')
     and not has_function_privilege('anon', p.oid, 'EXECUTE')
     and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and not exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0)
     and (p.proname not in ('ob_offers_luby_upsert', 'ob_offers_luby_disable', 'ob_cx_round_create')
          or (p.prosecdef and (p.proargnames)[p.pronargs] = 'p_dry_run'
              and pg_get_function_arguments(p.oid) like '%p_dry_run boolean DEFAULT true'));
  if v_n <> 9 then raise exception 'FALHOU %: % de 9', v_caso, v_n; end if;
  v_ok := v_ok + 1;

  -- ============================ 24 a trilha ============================
  v_caso := '24 ob_offers_luby_events: RLS + team_read, nada para anon/PUBLIC, authenticated so le, FK para a oferta';
  select string_agg(coalesce(a.grantee::regrole::text, 'PUBLIC') || ':' || a.privilege_type, ', ') into v_txt
    from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
   where c.oid = 'public.ob_offers_luby_events'::regclass
     and (a.grantee = 0 or a.grantee = 'anon'::regrole or (a.grantee = 'authenticated'::regrole and a.privilege_type <> 'SELECT'));
  if v_txt is not null
     or not (select relrowsecurity from pg_class where oid = 'public.ob_offers_luby_events'::regclass)
     or not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'ob_offers_luby_events'
                      and policyname = 'team_read' and cmd = 'SELECT' and roles = '{authenticated}')
     or not exists (select 1 from pg_constraint where conrelid = 'public.ob_offers_luby_events'::regclass and contype = 'f'
                      and confrelid = 'public.ob_offers_luby'::regclass) then
    raise exception 'FALHOU %: %', v_caso, coalesce(v_txt, 'rls/policy/fk');
  end if;
  v_ok := v_ok + 1;

  -- ============================ 25 M1: as variantes que escapavam ============================
  v_caso := '25 RF-03 (039d): as 21 variantes de superficie sao recusadas; a contracao "no" e o que se ve passam';
  foreach v_x in array c_ausentes_2 loop
    if public.ob_offers_luby_ausencia(array[v_x]) is distinct from v_x then
      raise exception 'FALHOU %: nao pegou "%"', v_caso, v_x;
    end if;
  end loop;
  foreach v_x in array c_ausentes || c_vistas loop
    if (public.ob_offers_luby_ausencia(array[v_x]) is not null) <> (v_x = any (c_ausentes)) then
      raise exception 'FALHOU %: a regra nova mudou o caso antigo "%"', v_caso, v_x;
    end if;
  end loop;
  v_got := pg_temp._t39_tup(v_base || '{"contraindicacoes": ["A empresa vende X", "A empresa não utiliza nuvem"]}', false);
  if v_got not like '22023|contraindicacao_como_ausencia: "A empresa não utiliza nuvem"%' then
    raise exception 'FALHOU % (upsert): %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 26 m5 + as gravadas ============================
  v_caso := '26 RF-03 (039d): sem fins lucrativos, a sigla SEM, a marca Sem Parar e no-code passam; as 13+ contraindicacoes gravadas tambem';
  foreach v_x in array c_vistas_2 loop
    if public.ob_offers_luby_ausencia(array[v_x]) is not null then
      raise exception 'FALHOU %: falso positivo em "%"', v_caso, v_x;
    end if;
  end loop;
  select count(*) filter (where public.ob_offers_luby_ausencia(contraindicacoes) is not null),
         coalesce(sum(cardinality(contraindicacoes)), 0)
    into v_n, v_n2
    from public.ob_offers_luby where setores is not null and id not like 'zzt39%';
  if v_n <> 0 or v_n2 < 13 then
    raise exception 'FALHOU % (gravadas): % ofertas casam, % contraindicacoes lidas', v_caso, v_n, v_n2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 27 m3: ordem fixa ============================
  v_caso := '27 setores na ordem da lista e mercados em ordem alfabetica: reenviar em outra ordem e sem_mudanca, sem evento';
  v_n := pg_temp._t39_ev('zzt39-a');
  v_j := pg_temp._t39_up(v_base || '{"setores": ["seguros", "software_produto"], "mercados": ["US", "BR"],
                                     "cargos_influenciam": ["Tech lead", "Arquiteto de software"]}', false);
  select * into v_row from public.ob_offers_luby where id = 'zzt39-a';
  if v_j ->> 'acao' <> 'sem_mudanca' or (v_j ->> 'version')::int <> 3 or pg_temp._t39_ev('zzt39-a') <> v_n
     or v_row.setores <> array['seguros', 'software_produto'] or v_row.mercados <> array['BR', 'US']
     or v_j -> 'oferta' -> 'mercados' <> '["BR", "US"]'::jsonb then
    raise exception 'FALHOU %: % / %', v_caso, v_j, row_to_json(v_row);
  end if;
  -- e as ofertas reais ja estao na ordem fixa (a 039d normalizou sem versao nova)
  select count(*) into v_n from public.ob_offers_luby l
   where l.setores is not null and id not like 'zzt39%'
     and (l.setores is distinct from array(select s from unnest(public.ob_cx_setores()) with ordinality t(s, n)
                                            where s = any (l.setores) order by n)
          or l.mercados is distinct from array(select m from unnest(l.mercados) m order by m collate "C"));
  if v_n <> 0 then raise exception 'FALHOU % (gravadas fora da ordem): %', v_caso, v_n; end if;
  v_ok := v_ok + 1;

  -- ============================ 28 m4: a lista de mercados ============================
  v_caso := '28 mercados da lista fechada (ob_cx_mercados): todo pais das sedes lidas tem codigo; UK e recusado, GB passa';
  select string_agg(distinct p, ', ') into v_txt
    from (select btrim(split_part(hq_location, ',', -1)) p from public.ob_cx_companies where hq_location is not null) s
   where p <> 'Global'
     and not exists (select 1 from jsonb_each(public.ob_cx_mercados()) e, jsonb_array_elements_text(e.value) nome
                      where lower(nome) = lower(s.p));
  if v_txt is not null then raise exception 'FALHOU %: paises sem codigo: %', v_caso, v_txt; end if;
  v_got := pg_temp._t39_tup(v_base || '{"mercados": ["BR", "UK"], "porte_minimo": {}}', false);
  if v_got not like '22023|mercado_invalido: "UK" nao esta(o) na lista de mercados. A lista: %GB%' then
    raise exception 'FALHOU % (UK): %', v_caso, v_got;
  end if;
  v_j := pg_temp._t39_up(v_base || '{"mercados": ["GB", "BR"], "porte_minimo": {"GB": 50}}', true);
  if v_j -> 'oferta' -> 'mercados' <> '["BR", "GB"]'::jsonb or v_j -> 'oferta' -> 'porte_minimo' <> '{"GB": 50}'::jsonb then
    raise exception 'FALHOU % (GB): %', v_caso, v_j -> 'oferta';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 29 m2: a trilha ============================
  v_caso := '29 a trilha guarda antes/depois (criada, editada, desativada, reativada) e o service_role nao escreve nela';
  if (select count(*) from public.ob_offers_luby_events where offer_id = 'zzt39-a' and acao = 'criada'
        and antes is null and depois = (select depois from public.ob_offers_luby_events where offer_id = 'zzt39-a' and acao = 'criada')
        and (select count(*) from jsonb_object_keys(depois)) = 9 and depois -> 'setores' = '["seguros", "software_produto"]'::jsonb) <> 1
     or not exists (select 1 from public.ob_offers_luby_events where offer_id = 'zzt39-a' and acao = 'editada' and version = 2
                      and antes ->> 'resolve' = 'Resolve um problema de teste' and depois ->> 'resolve' = 'Resolve outra coisa'
                      and antes -> 'sinais' -> 0 ->> 'texto' = 'COBOL no perfil'
                      and depois -> 'sinais' -> 0 ->> 'texto' = 'Delphi no perfil'
                      and (select count(*) from jsonb_object_keys(antes)) = 2)
     or not exists (select 1 from public.ob_offers_luby_events where offer_id = 'zzt39-a' and acao = 'desativada'
                      and antes = '{"active": true}'::jsonb and depois = '{"active": false}'::jsonb)
     or not exists (select 1 from public.ob_offers_luby_events where offer_id = 'zzt39-a' and acao = 'reativada'
                      and antes = '{"active": false}'::jsonb and depois = '{"active": true}'::jsonb)
     or not exists (select 1 from public.ob_offers_luby_events where offer_id = 'zzt39-a' and acao = 'editada' and version = 3
                      and antes = '{"cargos_influenciam": ["Tech lead"]}'::jsonb
                      and depois = '{"cargos_influenciam": ["Tech lead", "Arquiteto de software"]}'::jsonb) then
    raise exception 'FALHOU %: %', v_caso,
      (select string_agg(format('%s v%s antes=%s depois=%s', acao, version, antes, depois), ' ; ' order by id)
         from public.ob_offers_luby_events where offer_id = 'zzt39-a');
  end if;
  -- pela ACL (sem nomear privilegio): o service_role so pode ler
  select string_agg(a.privilege_type, ',') into v_txt
    from pg_class c, aclexplode(c.relacl) a
   where c.oid = 'public.ob_offers_luby_events'::regclass and a.grantee = 'service_role'::regrole
     and a.privilege_type <> 'SELECT';
  if v_txt is not null or not has_table_privilege('service_role', 'public.ob_offers_luby_events', 'SELECT') then
    raise exception 'FALHOU % (service_role escreve: %)', v_caso, v_txt;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 30 CHECKs novos ============================
  v_caso := '30 CHECK da lista de mercados (XX passa o formato e cai na lista) e CHECK de cargos (decidem vazio), isolados';
  v_txt := 'insert into public.ob_offers_luby (id, name, resolve, setores, porte_minimo, cargos_decidem, cargos_influenciam, '
        || 'sinais_v2, contraindicacoes, mercados) values (%L, ''n'', ''r'', ''{seguros}'', ''{}'', %L, ''{}'', '
        || '''[{"texto":"x","onde":"perfil","peso":"forte"}]'', ''{c}'', %L)';
  v_got := pg_temp._t39_chk(format(v_txt, 'zzt39-c9', '{CTO}', '{XX}'));
  if v_got <> '23514|ob_offers_luby_mercados_lista_check' then raise exception 'FALHOU % (mercado XX): %', v_caso, v_got; end if;
  v_got := pg_temp._t39_chk(format(v_txt, 'zzt39-c10', '{}', '{BR}'));
  if v_got <> '23514|ob_offers_luby_cargos_check' then raise exception 'FALHOU % (cargos): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 039: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 039 (catalogo formato 2 + snapshot + RF-03): %/% OK. SUITE ENCERRADA COM ROLLBACK.', v_ok, c_total;
end
$suite$;
