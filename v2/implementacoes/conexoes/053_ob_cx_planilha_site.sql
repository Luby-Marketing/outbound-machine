-- =============================================================================
-- 053_ob_cx_planilha_site.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 7.0 (prd-site-empresa-e-ofertas) - as seis colunas do site na planilha
--
-- RF-19: a planilha da revisao 1 (e, por reaproveitar as colunas, a da revisao 2) ganha seis colunas lidas do CACHE do site
-- (ob_cx_sites), so de leitura: "Setor (pelo site)", "Potencial cliente (pelo site)", "Concorrente (pelo site)", "Bom alvo (pelo
-- site)", "Paises (pelo site)" e "Ofertas que encaixam (pelo site)" - os titulos e a ordem sao da edge ob-cx-sheet (v5); o banco
-- devolve as CHAVES setor_site, potencial_cliente, concorrente, bom_alvo, paises_site, ofertas_site. Regras (contratos CX-161+):
--   * a leitura que vale: situacao 'lido', valida (valido_ate > now(), o que tambem cobre o invalidado_em do reler) e com decisao.
--     Sem isso (sem site, fora do ar, vencida, lido sem decisao), as seis celulas ficam VAZIAS - nunca "Nao" (RF-11).
--   * texto em portugues, sem codigo: o setor pela lista ob_cx_setor_legivel (uma traducao para cada codigo de ob_cx_setores()),
--     os paises por ob_cx_pais_legivel (nomes do CLDR em pt-BR, gerados pelo Intl.DisplayNames do Node 24/ICU 78), a confianca
--     escrita ("confianca media"), o motivo do bom alvo pela frase do banco (ob_cx_site_motivo_legivel; motivo de decisao
--     versao 1, livre, sai como veio - herdado da 3.0).
--   * "Bom alvo": a regra FINAL (ob_cx_site_bom_alvo_final, decisao 14: home sim OU deep com >= 1 oferta alta/media/baixa) - a
--     mesma que a nota viu; o "nao" da home que o aprofundamento virou aparece como "Sim, pelo site aprofundado" com o motivo da
--     home ao lado (herdado da 4.0, m6).
--   * "Concorrente": "Sim (confianca X)" - o campo concorrente nao tem confianca propria; vale a do bom alvo, a mesma que a triagem
--     grava no motivo_detalhe (047b). Na lista "ficou de fora" o Motivo do empresa_concorrente tambem ganha a confianca (a do
--     motivo_detalhe, a que a triagem viu): o piso de confianca do corte e decisao da dona (ponto aberto) e ela ve a duvida.
--   * "Ofertas que encaixam": do resumo do deep, so aderencia afirmada (alta/media/baixa, e "nao encaixa" para nenhuma; null =
--     nao da para saber = fora da celula), e so na VERSAO certa (m8): a oferta da rodada na versao do offer_snapshot; as outras,
--     na versao ATIVA do catalogo. Versao diferente nao aparece (nunca vira "nao encaixa").
--   * "Setor": quando o endereco do cadastro levou a outro dominio, a celula diz qual site foi lido - pela coluna
--     ob_cx_sites.redireciona_outro_dominio (m11 da 3.0), nunca por url_cadastro x url_lida.
--   * "Porte" (coluna que ja existia; herdado do review da 6.0, M1): a faixa (e a contagem do LinkedIn, quando ha) e a frase do
--     porte_alcanca CALCULADO PELO BANCO para a oferta da rodada - o mesmo mercado (sede -> paises do site v2 -> nenhum) e o
--     mesmo minimo que o ob_cx_pessoa entrega a nota: "alcanca o minimo de 200 funcionarios (Brasil)", "abaixo do minimo...",
--     "nao da para saber se alcanca o minimo..." (nunca "nao").
-- A VOLTA nao muda: as colunas do site sao reconhecidas pela edge e NAO vao ao banco (CX-163); ob_cx_apply_review e
-- ob_cx_apply_copy_review ficam como estao (aplicam so nota/justificativa e, na revisao 2, as mensagens).
-- Funcao viva que muda: ob_cx_review_row_values (guarda de md5 abaixo; prova reversa no registro). Cinco funcoes novas, puras
-- (immutable, search_path vazio, so o postgres executa). Nada fora do prefixo ob_cx_. So leitura.
-- =============================================================================

-- 0) guarda: o corpo vivo e o da 023b, e as regras que as colunas reusam sao as da 049/051/042e (senao, nada se aplica)
do $guarda$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_review_row_values(uuid)'::regprocedure) <> 'abd1bcdd1d16f19d1c15deba57068177'
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_site_bom_alvo_final(jsonb,jsonb)'::regprocedure) <> '2ba7dd9ef4af865c0c66e962a960cec4'
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_site_motivo_legivel(text)'::regprocedure) <> 'bbc320b655bc372bcb2fd8c35cc5ad14'
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_porte_alcanca(text,integer,integer)'::regprocedure) <> '4686a2df6f78d9f7f87413403f8721ed'
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_porte_minimo(text,jsonb)'::regprocedure) <> 'fa8619cab00b6b294522fe7a0d00bbfd'
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_mercado_da_empresa(text,jsonb,jsonb)'::regprocedure) <> 'ec81e0d71caacf8f7255207326e36de4'
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_pessoa(text,text,jsonb)'::regprocedure) <> '7cd007b86d8718f6fc6242719ade0908' then
    raise exception 'corpo_inesperado: ob_cx_review_row_values ou uma regra que ela reusa nao e a esperada - nada aplicado';
  end if;
end
$guarda$;

-- 1) o setor da lista fechada, por extenso (uma traducao por codigo de ob_cx_setores(); codigo desconhecido sai como veio)
create or replace function public.ob_cx_setor_legivel(p_setor text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_setor
    when 'servicos_financeiros' then 'Serviços financeiros'
    when 'seguros'              then 'Seguros'
    when 'saude'                then 'Saúde'
    when 'automotivo'           then 'Automotivo'
    when 'agronegocio'          then 'Agronegócio'
    when 'energia_utilities'    then 'Energia e serviços públicos (água, gás, luz)'
    when 'governo'              then 'Governo'
    when 'logistica'            then 'Logística'
    when 'telecomunicacoes'     then 'Telecomunicações'
    when 'varejo'               then 'Varejo'
    when 'industria'            then 'Indústria'
    when 'educacao'             then 'Educação'
    when 'software_produto'     then 'Software (produto próprio)'
    when 'servicos_de_ti'       then 'Serviços de TI'
    when 'consultoria'          then 'Consultoria'
    when 'outro'                then 'Outro setor'
    else p_setor end
$$;

-- 2) o pais pelo codigo ISO-2 (nomes do CLDR em pt-BR; codigo desconhecido sai como veio)
create or replace function public.ob_cx_pais_legivel(p_codigo text)
returns text
language sql
immutable
set search_path = ''
as $$
  select coalesce('{
    "AC": "Ilha de Ascensão", "AD": "Andorra", "AE": "Emirados Árabes Unidos", "AF": "Afeganistão", "AG": "Antígua e Barbuda", "AI": "Anguila",
    "AL": "Albânia", "AM": "Armênia", "AN": "Curaçao", "AO": "Angola", "AQ": "Antártida", "AR": "Argentina",
    "AS": "Samoa Americana", "AT": "Áustria", "AU": "Austrália", "AW": "Aruba", "AX": "Ilhas Aland", "AZ": "Azerbaijão",
    "BA": "Bósnia e Herzegovina", "BB": "Barbados", "BD": "Bangladesh", "BE": "Bélgica", "BF": "Burquina Faso", "BG": "Bulgária",
    "BH": "Barein", "BI": "Burundi", "BJ": "Benin", "BL": "São Bartolomeu", "BM": "Bermudas", "BN": "Brunei",
    "BO": "Bolívia", "BQ": "Países Baixos Caribenhos", "BR": "Brasil", "BS": "Bahamas", "BT": "Butão", "BU": "Mianmar (Birmânia)",
    "BV": "Ilha Bouvet", "BW": "Botsuana", "BY": "Bielorrússia", "BZ": "Belize", "CA": "Canadá", "CC": "Ilhas Cocos (Keeling)",
    "CD": "Congo - Kinshasa", "CF": "República Centro-Africana", "CG": "República do Congo", "CH": "Suíça", "CI": "Costa do Marfim", "CK": "Ilhas Cook",
    "CL": "Chile", "CM": "Camarões", "CN": "China", "CO": "Colômbia", "CP": "Ilha de Clipperton", "CQ": "Sark",
    "CR": "Costa Rica", "CS": "Sérvia", "CU": "Cuba", "CV": "Cabo Verde", "CW": "Curaçao", "CX": "Ilha Christmas",
    "CY": "Chipre", "CZ": "Tchéquia", "DD": "Alemanha", "DE": "Alemanha", "DG": "Diego Garcia", "DJ": "Djibuti",
    "DK": "Dinamarca", "DM": "Dominica", "DO": "República Dominicana", "DY": "Benin", "DZ": "Argélia", "EA": "Ceuta e Melilla",
    "EC": "Equador", "EE": "Estônia", "EG": "Egito", "EH": "Saara Ocidental", "ER": "Eritreia", "ES": "Espanha",
    "ET": "Etiópia", "FI": "Finlândia", "FJ": "Fiji", "FK": "Ilhas Malvinas", "FM": "Micronésia", "FO": "Ilhas Faroé",
    "FR": "França", "FX": "França", "GA": "Gabão", "GB": "Reino Unido", "GD": "Granada", "GE": "Geórgia",
    "GF": "Guiana Francesa", "GG": "Guernsey", "GH": "Gana", "GI": "Gibraltar", "GL": "Groenlândia", "GM": "Gâmbia",
    "GN": "Guiné", "GP": "Guadalupe", "GQ": "Guiné Equatorial", "GR": "Grécia", "GS": "Ilhas Geórgia do Sul e Sandwich do Sul", "GT": "Guatemala",
    "GU": "Guam", "GW": "Guiné-Bissau", "GY": "Guiana", "HK": "Hong Kong, RAE da China", "HM": "Ilhas Heard e McDonald", "HN": "Honduras",
    "HR": "Croácia", "HT": "Haiti", "HU": "Hungria", "HV": "Burquina Faso", "IC": "Ilhas Canárias", "ID": "Indonésia",
    "IE": "Irlanda", "IL": "Israel", "IM": "Ilha de Man", "IN": "Índia", "IO": "Território Britânico do Oceano Índico", "IQ": "Iraque",
    "IR": "Irã", "IS": "Islândia", "IT": "Itália", "JE": "Jersey", "JM": "Jamaica", "JO": "Jordânia",
    "JP": "Japão", "KE": "Quênia", "KG": "Quirguistão", "KH": "Camboja", "KI": "Quiribati", "KM": "Comores",
    "KN": "São Cristóvão e Névis", "KP": "Coreia do Norte", "KR": "Coreia do Sul", "KW": "Kuwait", "KY": "Ilhas Cayman", "KZ": "Cazaquistão",
    "LA": "Laos", "LB": "Líbano", "LC": "Santa Lúcia", "LI": "Liechtenstein", "LK": "Sri Lanka", "LR": "Libéria",
    "LS": "Lesoto", "LT": "Lituânia", "LU": "Luxemburgo", "LV": "Letônia", "LY": "Líbia", "MA": "Marrocos",
    "MC": "Mônaco", "MD": "Moldávia", "ME": "Montenegro", "MF": "São Martinho", "MG": "Madagascar", "MH": "Ilhas Marshall",
    "MK": "Macedônia do Norte", "ML": "Mali", "MM": "Mianmar (Birmânia)", "MN": "Mongólia", "MO": "Macau, RAE da China", "MP": "Ilhas Marianas do Norte",
    "MQ": "Martinica", "MR": "Mauritânia", "MS": "Montserrat", "MT": "Malta", "MU": "Maurício", "MV": "Maldivas",
    "MW": "Malaui", "MX": "México", "MY": "Malásia", "MZ": "Moçambique", "NA": "Namíbia", "NC": "Nova Caledônia",
    "NE": "Níger", "NF": "Ilha Norfolk", "NG": "Nigéria", "NH": "Vanuatu", "NI": "Nicarágua", "NL": "Países Baixos",
    "NO": "Noruega", "NP": "Nepal", "NR": "Nauru", "NU": "Niue", "NZ": "Nova Zelândia", "OM": "Omã",
    "PA": "Panamá", "PE": "Peru", "PF": "Polinésia Francesa", "PG": "Papua-Nova Guiné", "PH": "Filipinas", "PK": "Paquistão",
    "PL": "Polônia", "PM": "São Pedro e Miquelão", "PN": "Ilhas Pitcairn", "PR": "Porto Rico", "PS": "Territórios palestinos", "PT": "Portugal",
    "PW": "Palau", "PY": "Paraguai", "QA": "Catar", "RE": "Reunião", "RH": "Zimbábue", "RO": "Romênia",
    "RS": "Sérvia", "RU": "Rússia", "RW": "Ruanda", "SA": "Arábia Saudita", "SB": "Ilhas Salomão", "SC": "Seicheles",
    "SD": "Sudão", "SE": "Suécia", "SG": "Singapura", "SH": "Santa Helena", "SI": "Eslovênia", "SJ": "Svalbard e Jan Mayen",
    "SK": "Eslováquia", "SL": "Serra Leoa", "SM": "San Marino", "SN": "Senegal", "SO": "Somália", "SR": "Suriname",
    "SS": "Sudão do Sul", "ST": "São Tomé e Príncipe", "SU": "Rússia", "SV": "El Salvador", "SX": "Sint Maarten", "SY": "Síria",
    "SZ": "Essuatíni", "TA": "Tristão da Cunha", "TC": "Ilhas Turcas e Caicos", "TD": "Chade", "TF": "Territórios Franceses do Sul", "TG": "Togo",
    "TH": "Tailândia", "TJ": "Tadjiquistão", "TK": "Tokelau", "TL": "Timor-Leste", "TM": "Turcomenistão", "TN": "Tunísia",
    "TO": "Tonga", "TP": "Timor-Leste", "TR": "Turquia", "TT": "Trinidad e Tobago", "TV": "Tuvalu", "TW": "Taiwan",
    "TZ": "Tanzânia", "UA": "Ucrânia", "UG": "Uganda", "UK": "Reino Unido", "UM": "Ilhas Menores Distantes dos EUA", "US": "Estados Unidos",
    "UY": "Uruguai", "UZ": "Uzbequistão", "VA": "Cidade do Vaticano", "VC": "São Vicente e Granadinas", "VD": "Vietnã", "VE": "Venezuela",
    "VG": "Ilhas Virgens Britânicas", "VI": "Ilhas Virgens Americanas", "VN": "Vietnã", "VU": "Vanuatu", "WF": "Wallis e Futuna", "WS": "Samoa",
    "XK": "Kosovo", "YD": "Iêmen", "YE": "Iêmen", "YT": "Mayotte", "YU": "Sérvia", "ZA": "África do Sul",
    "ZM": "Zâmbia", "ZR": "Congo - Kinshasa", "ZW": "Zimbábue"
  }'::jsonb ->> p_codigo, p_codigo)
$$;

-- 3) a confianca escrita
create or replace function public.ob_cx_confianca_legivel(p_confianca text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_confianca when 'alta' then 'alta' when 'media' then 'média' when 'baixa' then 'baixa' end
$$;

-- 4) as seis celulas do site, de UMA leitura (decisao + resumo). Sem decisao: objeto vazio (as seis vazias, nunca "Nao").
--    p_oferta = o offer_snapshot da rodada; p_catalogo = {id: {name, version}} das ofertas ATIVAS (as outras ofertas do resumo
--    so aparecem na versao ativa); p_url_lida/p_outro_dominio = qual site foi lido, quando o cadastro levou a outro dominio.
create or replace function public.ob_cx_site_celulas(p_decisao jsonb, p_resumo jsonb, p_oferta jsonb, p_catalogo jsonb,
                                                     p_url_lida text default null, p_outro_dominio boolean default null)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p_decisao) is distinct from 'object' then '{}'::jsonb else jsonb_build_object(
    'setor_site',
      nullif(concat_ws(' ',
        public.ob_cx_setor_legivel(p_decisao #>> '{setor,valor}'),
        case when p_outro_dominio and h.host is not null then '(site lido em ' || h.host || ', outro domínio)' end), ''),
    'potencial_cliente',
      case p_decisao #>> '{potencial_cliente,valor}' when 'sim' then 'Sim' when 'nao' then 'Não' end,
    'concorrente',
      case p_decisao #>> '{concorrente,valor}'
        when 'sim' then 'Sim' || coalesce(' (confiança ' || public.ob_cx_confianca_legivel(p_decisao #>> '{bom_alvo,confianca}') || ')', '')
        when 'nao' then 'Não' end,
    'bom_alvo',
      case public.ob_cx_site_bom_alvo_final(p_decisao, p_resumo)
        when 'sim' then
          case when p_decisao #>> '{bom_alvo,valor}' = 'sim'
               then 'Sim - ' || coalesce(b.motivo, 'sem motivo escrito') || coalesce(' (confiança ' || b.conf || ')', '')
               when p_decisao #>> '{bom_alvo,valor}' = 'nao'
               then 'Sim, pelo site aprofundado (a página inicial dizia não: ' || coalesce(b.motivo, 'sem motivo escrito')
                    || coalesce('; confiança ' || b.conf, '') || ')'
               else 'Sim, pelo site aprofundado' end
        when 'nao' then 'Não - ' || coalesce(b.motivo, 'sem motivo escrito') || coalesce(' (confiança ' || b.conf || ')', '')
      end,
    'paises_site',
      (select string_agg(public.ob_cx_pais_legivel(x.p ->> 'valor'), ', ' order by x.o)
         from jsonb_array_elements(case when jsonb_typeof(p_decisao -> 'paises') = 'array' then p_decisao -> 'paises'
                                        else '[]'::jsonb end) with ordinality as x(p, o)),
    'ofertas_site',
      (select string_agg(y.nome || ': ' || case y.ad when 'alta' then 'aderência alta' when 'media' then 'aderência média'
                                                     when 'baixa' then 'aderência baixa' else 'não encaixa' end,
                         '; ' order by array_position(array['alta','media','baixa','nenhuma'], y.ad), y.nome)
         from (select coalesce(case when o.x ->> 'oferta_id' = p_oferta ->> 'id' then p_oferta ->> 'name' end,
                               p_catalogo #>> array[o.x ->> 'oferta_id', 'name'], o.x ->> 'oferta_id') as nome,
                      o.x ->> 'aderencia' as ad
                 from jsonb_array_elements(case when jsonb_typeof(p_resumo -> 'ofertas') = 'array' then p_resumo -> 'ofertas'
                                                else '[]'::jsonb end) as o(x)
                where o.x ->> 'aderencia' in ('alta', 'media', 'baixa', 'nenhuma')
                  and case when o.x ->> 'oferta_id' = p_oferta ->> 'id'
                           then o.x -> 'versao_oferta' = p_oferta -> 'version'
                           else o.x -> 'versao_oferta' = p_catalogo #> array[o.x ->> 'oferta_id', 'version'] end) as y)
  ) end
  from (select public.ob_cx_site_motivo_legivel(p_decisao #>> '{bom_alvo,motivo}') as motivo,
               public.ob_cx_confianca_legivel(p_decisao #>> '{bom_alvo,confianca}') as conf) as b,
       (select nullif(regexp_replace(lower(substring(coalesce(p_url_lida, '') from '^[A-Za-z][A-Za-z0-9+.-]*://([^/:?#]+)')),
                                     '^www\.', ''), '') as host) as h
$$;

-- 5) a celula "Porte": a faixa (com a contagem do LinkedIn, quando ha) e o porte_alcanca do BANCO para a oferta da rodada.
--    p_mercado = o mesmo que o ob_cx_pessoa calcula (ob_cx_mercado_da_empresa: sede -> paises do site v2 -> nenhum).
--    Snapshot sem porte_minimo (formato 1): so a faixa, como antes.
create or replace function public.ob_cx_porte_planilha(p_range text, p_count integer, p_mercado text, p_oferta jsonb)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when jsonb_typeof(p_oferta -> 'porte_minimo') is distinct from 'object' then public.ob_cx_porte(p_range, p_count)
    else concat_ws(' - ',
      case when nullif(btrim(p_range), '') is not null and p_count is not null
           then btrim(p_range) || ' funcionários (' || p_count || ' no LinkedIn)'
           else public.ob_cx_porte(p_range, p_count) end,
      case
        when m.minimo is null then
          'a oferta não pede porte mínimo' || coalesce(' para ' || public.ob_cx_pais_legivel(p_mercado), '')
        else
          case public.ob_cx_porte_alcanca(p_range, p_count, m.minimo)
            when 'sim' then 'alcança o mínimo de '
            when 'nao' then 'abaixo do mínimo de '
            else 'não dá para saber se alcança o mínimo de ' end
          || m.minimo || ' funcionários'
          || coalesce(' (' || public.ob_cx_pais_legivel(p_mercado) || ')', ' (mercado da empresa fora da oferta ou desconhecido: vale o menor mínimo)')
      end)
  end
  from (select public.ob_cx_porte_minimo(p_mercado, p_oferta) as minimo) as m
$$;

-- 6) as linhas da planilha: as chaves de antes + as seis do site, o Porte com o porte_alcanca, e a confianca no Motivo do concorrente
create or replace function public.ob_cx_review_row_values(p_round_id uuid)
returns table (item_id uuid, status text, score smallint, nome_ordem text, valores jsonb)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with cat as (
    -- as ofertas ATIVAS do catalogo: "Ofertas que encaixam" casa a versao das que nao sao a da rodada (m8)
    select coalesce(jsonb_object_agg(o.id, jsonb_build_object('name', o.name, 'version', o.version)), '{}'::jsonb) as j
      from public.ob_offers_luby o
     where o.active
  )
  select it.id, it.status, it.score,
         lower(coalesce(nullif(btrim(concat_ws(' ', n.first_name, n.last_name)), ''), it.public_identifier)),
         jsonb_build_object(
           'id',                it.id::text,
           'nome',              nullif(btrim(concat_ws(' ', n.first_name, n.last_name)), ''),
           'cargo',             p.title,
           'empresa',           coalesce(nullif(btrim(c.name), ''), p.company_name),
           'industria',         c.industry,
           'porte',             case when c.company_slug is not null then
                                  public.ob_cx_porte_planilha(c.employee_count_range, c.employee_count,
                                    public.ob_cx_mercado_da_empresa(c.hq_location,
                                      case when st.decisao -> 'versao' = '2'::jsonb then st.decisao end, r.offer_snapshot),
                                    r.offer_snapshot) end,
           'setor_site',        sc.j ->> 'setor_site',
           'potencial_cliente', sc.j ->> 'potencial_cliente',
           'concorrente',       sc.j ->> 'concorrente',
           'bom_alvo',          sc.j ->> 'bom_alvo',
           'paises_site',       sc.j ->> 'paises_site',
           'ofertas_site',      sc.j ->> 'ofertas_site',
           'oferta',            r.offer_snapshot->>'name',
           'nota',              it.score::text,
           'justificativa',     it.justificativa,
           'idioma',            r.language,
           'em_campanha',       public.ob_cx_em_campanha_legivel(it.em_campanha),
           'ja_respondeu',      case when it.ja_respondeu then 'sim' end,
           'perfil',            coalesce(n.public_profile_url, 'https://www.linkedin.com/in/' || it.public_identifier),
           'motivo',            case when it.status in ('sem_dado','suprimido','cortado','removido')
                                     then public.ob_cx_motivo_legivel(it.motivo, it.motivo_detalhe)
                                          || case when it.motivo = 'empresa_bloqueada' and nullif(btrim(bc.motivo), '') is not null
                                                  then ' - motivo: ' || btrim(bc.motivo) else '' end
                                          || case when it.motivo = 'empresa_concorrente'
                                                   and public.ob_cx_confianca_legivel(it.motivo_detalhe->>'confianca') is not null
                                                  then ' - confiança ' || public.ob_cx_confianca_legivel(it.motivo_detalhe->>'confianca')
                                                  else '' end end)
    from public.ob_cx_round_items it
    join public.ob_cx_rounds r on r.id = it.round_id
    cross join cat
    left join public.ob_cx_network n on n.unipile_account_id = r.unipile_account_id and n.public_identifier = it.public_identifier
    left join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
    left join public.ob_cx_companies c on c.company_slug = p.company_slug
    left join public.block_company bc on bc.id::text = it.motivo_detalhe->>'block_company_id'
    left join lateral (select s.decisao, s.resumo, s.url_lida, s.redireciona_outro_dominio
                         from public.ob_cx_sites s
                        where s.company_slug = c.company_slug and s.valido_ate > now() and s.situacao = 'lido'
                          and jsonb_typeof(s.decisao) = 'object') st on true
    left join lateral (select public.ob_cx_site_celulas(st.decisao, st.resumo, r.offer_snapshot, cat.j,
                                                        st.url_lida, st.redireciona_outro_dominio) as j) sc on true
   where it.round_id = p_round_id;
$$;

comment on function public.ob_cx_site_celulas(jsonb, jsonb, jsonb, jsonb, text, boolean) is
  'As seis colunas do site na planilha (053, tarefa 7.0 de prd-site-empresa-e-ofertas, RF-19): setor, potencial cliente, '
  'concorrente (com a confianca do bom alvo), bom alvo FINAL com motivo e confianca, paises e ofertas que encaixam (so na versao '
  'certa: a da rodada no snapshot, as outras na ativa). Sem decisao = objeto vazio (celulas vazias, nunca "Nao"). Texto em portugues.';
comment on function public.ob_cx_porte_planilha(text, integer, text, jsonb) is
  'A celula Porte da planilha (053): a faixa, a contagem do LinkedIn e a frase do ob_cx_porte_alcanca para a oferta da rodada, '
  'no mesmo mercado e minimo que o ob_cx_pessoa entrega a nota. "nao_da_para_saber" nunca vira "abaixo".';
comment on function public.ob_cx_review_row_values(uuid) is
  'Os valores da planilha da revisao (023b + 053): as colunas de antes, as seis do site (so leitura - a edge nao as devolve ao '
  'banco na volta), o Porte com o porte_alcanca e a confianca no Motivo do concorrente.';

revoke all on function public.ob_cx_setor_legivel(text) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_pais_legivel(text) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_confianca_legivel(text) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_celulas(jsonb, jsonb, jsonb, jsonb, text, boolean) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_porte_planilha(text, integer, text, jsonb) from public, anon, authenticated, service_role;
