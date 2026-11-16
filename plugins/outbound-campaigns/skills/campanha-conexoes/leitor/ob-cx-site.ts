// ob-cx-site — a leitura do site das empresas da rede (prd-site-empresa-e-ofertas: a home na 3.0, o aprofundamento e o
// Markdown no Storage na 4.0). Contratos CX-87.. no conexoes/README.md; aqui, so o mapa.
//
// POST + header x-li-secret (FALHA FECHADA antes de ler o corpo), corpo {action, ...}; verify_jwt=false;
// `export handler(req, now, dormir)` para o harness Node.
//   poll   {round_id?, limite?, purga?} -> pega jobs (ob_cx_site_claim), processa (home ou deep) e grava pelo escritor
//          unico (ob_cx_site_apply). Sem dry_run: autoriza a rodada ativa (o "sim" da etapa 5). limite 1-50 (padrao 50).
//          purga: true (o kick SEM trabalho e com Markdown a purgar) -> so o lease, a purga e o release; nao encadeia.
//          -> {ok, worker_ocupado, processados, lidos, sem_decisao, sem_site, bloqueados, fora_do_ar, sem_conteudo,
//              concorrentes, aprofundar, aprofundados, paginas, ganchos, markdown_falhou, retentar, configuracao, falhou,
//              apply_falhou, reinvocar, kick, purga, parou_por, o_que_fazer, custo:{creditos, usd}, creditos_saldo, ms}
//   cancel {round_id, dry_run?} -> ob_cx_site_cancel; dry_run TRUE por padrao (CX-23).
// Adaptador: quem decide o que ler, o teto, as tentativas, a validade e o que se grava sao as RPCs ob_cx_site_*.
//
// HOME (3.0): 1. o ENDERECO do cadastro (normalizado; vagas de terceiros -> so_vagas_de_terceiros; agregador/rede social
//   -> sem_site, salvo a empresa que E a plataforma; encurtador e rastreio seguidos ate 5 saltos, host validado em todo
//   salto; a home e a RAIZ do destino, salvo raiz de idioma; sem query). 2. o robots.txt pelo RFC 9309 ANTES de qualquer
//   GET na origem (4xx = pode ler; 5xx/rede = 2a tentativa pelo provedor, que falha fechado; senao robots_inalcancavel).
//   3. a home (/scrape) no ritmo do plano (CRAWL4AI_POR_MINUTO, CRAWL4AI_SIMULTANEAS). 4. a DECISAO pelo prompt
//   ob_cx_site_home_v2 (jev-router, json_schema strict + require_parameters, SEM data_collection - decisao da dona). 5. a
//   CONFERENCIA de cada trecho em todos os niveis (sem evidencia = descartado; motivo do bom alvo em codigo coerente).
//   RF-11 pelo codigo: so ha decisao com a pagina LIDA e o modelo dizendo que e o site; o resto vai SEM decisao.
// DEEP (4.0; o job so existe no RF-14 - desde a 5.0, v10, tambem o "nao" de quem e potencial cliente: a rede de protecao
//   da decisao 13 da dona): 1. o robots da origem (Crawl-delay acima de CRAWL_DELAY_MAX_MS = crawl_delay_alto,
//   sem pagar a home) e a home de novo com os links; 2. ate NIVEIS_MAX niveis (a home e o 1) e PAGINAS_MAX paginas do
//   MESMO site (www. x raiz), permitidas pelo robots, nunca equipe/login/blog/arquivo, na ordem de PRIORIDADE, por
//   /scrape/batch (cortado no prazo; com Crawl-delay, uma pagina por pedido e nenhum sono alem do fim da leitura); 3. o
//   RESUMO pelo prompt ob_cx_site_deep_v1 (Sonnet 5.5, json_schema strict, require_parameters, data_collection DENY, SEM
//   temperature) e a conferencia na pagina da URL citada (gancho sem URL cai; o fato com o numero, a grandeza e as palavras
//   com maiuscula do trecho; cargo + nome de pessoa cai; aderencia sem evidencia = nao da para saber); 4. o Markdown
//   em cx-sites/<company_slug>/<lido_em>/<n>.md SO depois do resumo valer. No fim do poll, a PURGA (o banco lista,
//   ob_cx_site_purga_lista; a edge apaga): nenhum objeto no bucket sem o registro em ob_cx_sites.
//
// UM WORKER POR VEZ (CX-98): um worker_id por poll em toda claim; sem o lease, fim. No fim (try/finally): purga,
// worker_release e SO DEPOIS o kick. v11 (5.0): o job que volta `sem_tempo` sem custo para a faixa. v12 (review M3 da
// 5.0): o `sem_tempo` sem custo de quem NAO caberia nem com o poll inteiro (o tempo do proprio job ate a vez + o que ela
// exige passa de PRAZO_MS) vai como `sem_tempo_no_inicio` - o banco conta e recua (nao_cabe_no_poll na 5a, 045d) e a
// faixa segue; o de quem so chegou tarde continua `sem_tempo` (nao conta, sem recuo) e para a faixa.
// TEMPO (a requisicao cai em 150 s; leases de 420 s): nenhum job comeca depois de INICIO_MS; nenhuma chamada passa de
//   PRAZO_MS; a IA so comeca com o timeout INTEIRO pela frente (abortada, e cobrada - estimada pelo teto); no deep a
//   leitura para em prazo - DEEP_FIM_MS (o resumo + o upload). Pior caso depois do prazo: apply 2 x 8 s + release + kick
//   = 142 s; a purga so roda com 2 x DB_TIMEOUT_MS antes do prazo.
// FALHAS pela NATUREZA (RF-24): configuracao PARA TUDO (o DISJUNTOR c.parado: nada mais e pago; parou_por e o_que_fazer):
//   402 e 401 do crawl4ai, 403 sem o codigo dele, e do OpenRouter chave, credito, parametros, politica, modelo, 503 de
//   roteamento. Transitorio (volta a fila): 429, 503, 5xx, 502 sem codigo, rede, silencio, falta de tempo. Dado da empresa
//   (so com o codigo do provedor): blocked, login-wall, no-answer, origin-error. A falha da IA de UMA empresa e dela.
// LGPD: o texto da pagina NUNCA sai daqui (log, resposta, banco) - so trechos curtos conferidos e contadores; o Markdown
//   vai so para o bucket privado. Erro inesperado e logado so pelo NOME. Ao modelo vai o cadastro da EMPRESA.
//
// 9.0 (revisao de 26/10) - O LEITOR LOCAL. Este arquivo e o codigo do leitor no computador de quem roda a analise
// (plugins/.../campanha-conexoes/leitor/); a edge publicada ob-cx-site virou um stub 410 e a v12 fica como registro em
// edge-functions/ob-cx-site/v12-nuvem.ts. O leitor carrega este arquivo como o harness da 043 (carregar.mjs) e troca as
// pontas FORA daqui: o fetch de api.crawl4ai.com vai ao servidor local (servidor_crawl4ai.py), o de openrouter.ai ao
// adaptador do claude -p (adaptador-claude.mjs), o createClient e o cliente da edge fina ob-cx-site-local (cliente-fino.mjs)
// e as paginas que este codigo pede direto passam pela conferencia do IP (rede.mjs). Aqui, so as BORDAS do MODO LOCAL
// (OB_CX_SITE_LOCAL=1), cada uma marcada "9.0": o segredo e o header proprios (x-cx-site-local, nunca o LI_PUSH_SECRET),
// a rodada obrigatoria (o lease e da analise), as fontes de custo locais (local_*, claude_code_site_*: US$ 0, sem
// creditos, com o equivalente em API) e os motivos leitor_* e claude_* (localizar), o destino interno que a rede recusa
// (fora_do_ar/destino_interno), os codigos novos de configuracao (LEITOR_CONFIG, CLAUDE_CONFIG: o disjuntor) e o fim do
// poll sem a purga e sem o kick (o laco do leitor faz os dois). No modo da nuvem (a 043 do arquivo), nada muda.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

export const ACTOR = "ob-cx-site";
export const PROMPT_ID = "ob_cx_site_home_v2";
export const MARCADORES = ["{{ofertas}}", "{{cadastro}}", "{{url}}", "{{pagina}}"];
export const C4 = "https://api.crawl4ai.com";
export const OPENROUTER = "https://openrouter.ai/api/v1/chat/completions";

export const INICIO_MS = 45_000;
export const PRAZO_MS = 110_000;
export const DB_TIMEOUT_MS = 8_000;
export const DESTINO_MS = 8_000;
export const ROBOTS_MS = 8_000;
export const ROBOTS_C4_MS = 20_000;
export const SCRAPE_MS = 40_000;
// a IA: na 3.5, ate 39 s; so comeca com o timeout INTEIRO pela frente (m1: a abortada e paga e perdida)
export const IA_MS = 45_000;
export const IA_MIN_MS = IA_MS;
export const CHAMADA_MIN_MS = 3_000;
// o lease do worker e de cada job (ob_cx_site_parametros().lease_s): acima da parede de 400 s do plano Pro
export const LEASE_S = 420;
export const MAX_REDIRECTS = 5;
export const ROBOTS_MAX_BYTES = 512_000;
export const PAGINA_MAX = 15_000;
export const PAGINA_MIN = 150;
// o raciocinio conta no max_tokens; 5.000 cabem no IA_MS na geracao mais lenta medida (~122 tokens/s): a saida longa
// vira saida_cortada (custo real), nao aborto pago (m1 do review da 3.0)
export const MAX_TOKENS_IA = 5_000;
// o esforco de raciocinio pedido ao roteador: null (m2 do review da 3.0: o jev aceitou "low" e nao reduziu - CX-115)
export const RACIOCINIO: { effort: string; exclude: boolean } | null = null;
// custo de IA desconhecido (sem usage.cost, ou abortada) NAO e zero: o teto de uma chamada de IA_MS
export const IA_CUSTO_ESTIMADO_USD = 0.03;
// m8 do review: campo de JUIZO precisa de um trecho que MOSTRE o valor (8 caracteres nao mostram)
export const TRECHO_JUIZO_MIN = 20;
// creditos desconhecidos de uma leitura que deu certo (sem x-c4-cost): o maximo da home (ob_cx_site_parametros)
export const CREDITOS_DESCONHECIDOS = 2;
export const LIMITE_PADRAO = 50;
export const RITMO_PADRAO = { por_minuto: 10, simultaneas: 2 };
// 9.0: os motivos novos do leitor local - lista FECHADA. Os de configuracao param a leitura inteira (o disjuntor); os outros
// sao passageiros (voltam a fila). leitor_* vem do servidor local (codigo no `error` da resposta) ou do roteador; claude_*,
// do adaptador do claude -p (codigo no `error.code`).
export const LEITOR_CONFIG = ["leitor_navegador_quebrado", "leitor_versao_errada", "leitor_servidor_fora", "leitor_pedido_invalido"];
export const LEITOR_PASSAGEIRO = ["leitor_site_429"];
export const CLAUDE_CONFIG = ["claude_cota_esgotada", "claude_sem_login", "claude_ausente", "claude_saida_ilegivel", "claude_pedido_invalido"];
export const CLAUDE_PASSAGEIRO = ["claude_sem_resposta", "claude_erro_api", "claude_falha_de_rede"];
// ---- o aprofundamento (4.0). RF-15: ate 4 niveis (a home e o 1) e 20 paginas (= ob_cx_site_parametros().deep).
export const PROMPT_DEEP_ID = "ob_cx_site_deep_v1";
export const MARCADORES_DEEP = ["{{ofertas}}", "{{cadastro}}", "{{url}}", "{{paginas}}"];
export const BUCKET = "cx-sites";
export const NIVEIS_MAX = 4;
export const PAGINAS_MAX = 20;
// o lote: no maximo 40 s (na sonda, 9 paginas em 37,6 s); o que chegou ate o corte fica e o custo gravado e o das linhas
// que chegaram (se o provedor cobra a pagina nao entregue nao esta provado - divida m4 do review da 4.0)
export const LOTE_MS = 40_000;
// o resumo (Sonnet 5.5): na sonda, 7-10 s com ~12 mil tokens de entrada e ~1,1 mil de saida; 4.000 de saida cabem em 50 s
export const IA_DEEP_MS = 50_000;
export const MAX_TOKENS_DEEP = 4_000;
export const RACIOCINIO_DEEP = { effort: "low", exclude: true };
// abortada ou sem usage.cost: o teto de uma chamada de 50 s (16 mil tokens de entrada + 4 mil de saida ~ US$ 0,07)
export const IA_DEEP_CUSTO_ESTIMADO_USD = 0.07;
export const STORAGE_MS = DB_TIMEOUT_MS;
export const DEEP_FIM_MS = IA_DEEP_MS + STORAGE_MS;
export const DEEP_LEITURA_MIN_MS = 10_000;
// M1 do review da 4.0: Crawl-delay acima disto nao deixa a home e 2 paginas antes do resumo num poll - o deep fecha SEM
// pagar a home (crawl_delay_alto). A leitura para FOLGA_MS antes de prazo - DEEP_FIM_MS (o corte do lote leva uns ms).
export const CRAWL_DELAY_MAX_MS = 20_000;
export const FOLGA_MS = 1_000;
// o texto ao modelo: cada pagina ate 4.000 caracteres e o total ate 24.000 - a entrada e ~80% do custo do resumo (4.4: com
// 32.000, 17-20 mil tokens de entrada e US$ 0,042-0,047 por empresa, acima da meta de US$ 0,05 com os creditos)
export const PAGINA_DEEP_MAX = 4_000;
export const TEXTO_DEEP_MAX = 24_000;
export const MD_MAX = 500_000;
export const GANCHOS_MAX = 5;
export const ADERENCIAS = ["alta", "media", "baixa", "nenhuma"];
// pagina de EQUIPE nunca e lida (nome de pessoa nunca vira contato) - o MESMO texto de ob_cx_site_url_de_equipe (044d;
// m2 do review da 4.0: governanca, conselho, corpo clinico...; o falso positivo de produto - /time-tracking - e aceito)
export const EQUIPE = new RegExp("(^|/)(nossa-|nosso-|nossas-|nossos-|our-|meet-the-|the-)?(equipe|time|team|lideran(c|ç|%c3%a7)a|leadership|diretoria|directors|board|conselhos?|governan(c|ç|%c3%a7)a|governance|executiv(o|os|es)|management|administra(c|ç|%c3%a7)(a|ã|%c3%a3)o|people|pessoas|colaboradores|staff|s(o|ó|%c3%b3)cios|founders|fundadores|corpo-cl(i|í|%c3%ad)nico|m(e|é|%c3%a9)dicos|doctors|physicians|advogados|lawyers|attorneys|professores|faculty|especialistas|experts)(/|$|[-_.])");
// m3 do review da 4.0: blog e noticias fora (o PRD: nao sao gatilho de mensagem)
const EXCLUIR = /(^|\/)(login|signin|sign-in|entrar|cadastro|conta|account|minha-conta|carrinho|cart|checkout|privacidade|privacy|cookies?|termos|terms|lgpd|aviso-legal|legal|wp-admin|wp-login|feed|tags?|category|categoria|author|autor|search|busca|blogs?|not[ií]cias?|news|imprensa|sala-de-imprensa|press|na-m[ií]dia|artigos|articles)(\/|$|[-_.])|\.(pdf|jpe?g|png|gif|svg|webp|ico|zip|rar|docx?|xlsx?|pptx?|mp[34]|avi|xml|json|css|js|txt)$/;
// RF-15: servicos/solucoes/produtos, sobre, cases/clientes, carreiras - nessa ordem; o resto depois
export const PRIORIDADE = [/servi[cç]|solu[cç]|solution|produto|product|plataforma|platform/,
  /sobre|about|quem-somos|institucional|empresa|company|historia|history/, /case|cliente|customer|portfolio|sucesso|success/,
  /carreira|career|trabalhe|vagas|jobs?\b|join/];
export const UA = "Mozilla/5.0 (compatible; LubyOutbound/1.0; +https://luby.com.br)";

// a lista fechada de setores (= ob_cx_setores(), 039b; a suite 043 confere contra o arquivo)
export const SETORES = ["servicos_financeiros", "seguros", "saude", "automotivo", "agronegocio", "energia_utilities",
  "governo", "logistica", "telecomunicacoes", "varejo", "industria", "educacao", "software_produto", "servicos_de_ti",
  "consultoria", "outro"];

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type Natureza = "configuracao" | "transitorio" | "provedor" | "dado" | "pedido";
type Regra = { natureza: Natureza; http: number; o_que_fazer: string };

export const FALHAS: Record<string, Regra> = {
  nao_autorizado:   { natureza: "pedido", http: 401, o_que_fazer: "Mandar o header x-li-secret com o LI_PUSH_SECRET do Vault." },
  metodo_invalido:  { natureza: "pedido", http: 405, o_que_fazer: "So POST." },
  corpo_invalido:   { natureza: "pedido", http: 400, o_que_fazer: "Mandar JSON {action, ...}." },
  acao_invalida:    { natureza: "pedido", http: 400, o_que_fazer: "As acoes sao poll e cancel." },
  round_id_invalido:{ natureza: "pedido", http: 400, o_que_fazer: "round_id e o uuid da rodada (obrigatorio no cancel)." },
  dry_run_invalido: { natureza: "pedido", http: 400, o_que_fazer: "dry_run e true (simular, o padrao) ou false (gravar)." },
  limite_invalido:  { natureza: "pedido", http: 400, o_que_fazer: "limite e um inteiro de 1 a 50." },
  secret_ausente:   { natureza: "configuracao", http: 500, o_que_fazer: "Cadastrar o segredo nomeado em detalhe nos Edge Function Secrets do projeto; vale sem redeploy." },
  prompt_ausente:   { natureza: "configuracao", http: 500, o_que_fazer: "O prompt de detalhe.prompt_id (prompts + prompt_configs ativo, com llm_model e os marcadores) nao esta no banco: aplicar a 042d (home) ou a 044 (deep)." },
  sem_oferta_ativa: { natureza: "configuracao", http: 409, o_que_fazer: "Nenhuma oferta ativa no formato 2 em ob_offers_luby: sem ofertas nao ha como decidir potencial cliente." },
  rodada_inexistente:{ natureza: "pedido", http: 404, o_que_fazer: "Conferir o round_id." },
  db_indisponivel:  { natureza: "transitorio", http: 503, o_que_fazer: "O banco nao respondeu: chamar de novo em alguns minutos." },
  db_erro:          { natureza: "configuracao", http: 500, o_que_fazer: "O banco recusou com erro de SQL ou do PostgREST: ver o codigo em detalhe e o log da edge." },
  recusa_do_banco:  { natureza: "configuracao", http: 500, o_que_fazer: "Uma RPC da feature recusou a chamada da edge (codigo em detalhe): edge e banco fora de contrato." },
};

export type Falha = { motivo: string; detalhe?: Record<string, unknown> };

// O que fazer quando o DISJUNTOR para o poll (parou_por): so motivo de configuracao - a rodada fica parada (o apply gravou
// site_credito_esgotado|site_configuracao) ate o site_retomado. Nenhuma empresa ficou marcada por isso.
export function oQueFazer(motivo: string | null): string | null {
  if (!motivo) return null;
  if (/^(no_credit|plan_cap|spend_cap)$/.test(motivo)) return "O crawl4ai esta sem credito ou no teto do plano/gasto: recarregar ou subir o teto e religar a rodada (site_retomado).";
  if (/^crawl4ai_/.test(motivo)) return "O crawl4ai recusou a CONTA (chave ou acesso; 403 sem o codigo do provedor): conferir CRAWL4AI_API_KEY e o plano e religar a rodada.";
  if (/^openrouter_(chave_recusada|sem_credito)$/.test(motivo)) return "O OpenRouter recusou a chave ou esta sem credito: conferir OPENROUTER_API_KEY e o saldo e religar a rodada.";
  if (/^openrouter_/.test(motivo)) return "O roteador da IA nao atende o pedido (json_schema strict + require_parameters, politica de dados ou modelo de prompt_configs): conferir o modelo e a conta no OpenRouter e religar a rodada.";
  // 9.0: o leitor local
  if (motivo === "claude_cota_esgotada") return "A cota do Claude da pessoa acabou: a leitura continua quando a cota voltar (religar a rodada).";
  if (motivo === "claude_sem_login") return "O Claude Code nao esta com login: rodar /login no Claude Code e religar a rodada.";
  if (motivo === "claude_ausente") return "O Claude Code nao foi achado no computador: instalar o Claude Code e religar a rodada.";
  if (/^claude_/.test(motivo)) return "O Claude Code respondeu fora do formato esperado (versao nova?): conferir o adaptador do leitor e religar a rodada.";
  if (motivo === "leitor_versao_errada") return "A versao do crawl4ai do leitor nao e a 0.9.5: reinstalar o leitor e religar a rodada.";
  if (/^leitor_/.test(motivo)) return "O leitor do computador quebrou (o navegador ou o servidor local): reinstalar o navegador do leitor e religar a rodada.";
  return null;
}

function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}
const obj = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? v as Record<string, unknown> : null;
const str = (v: unknown): string => (typeof v === "string" ? v : "");

// ---------------------------------------------------------------- texto e conferencia (LGPD: nada disto sai)
// O Markdown que vai ao modelo: sem imagens, link vira o proprio texto (o trecho que ele copiar e o que esta aqui).
export function limparMarkdown(md: string): string {
  return md.replace(/!\[[^\]]*\]\([^)]*\)/g, " ").replace(/\[([^\]]*)\]\([^)]*\)/g, "$1");
}
// A forma comparavel: minusculas, NFKC, aspas e tracos unificados, marcas de Markdown fora, espacos juntados. Os dois
// lados (pagina e trecho) passam pela MESMA funcao.
export function normalizar(s: string): string {
  return limparMarkdown(s).normalize("NFKC").toLowerCase()
    .replace(/[\u{201C}\u{201D}\u{201E}\u{00AB}\u{00BB}]/gu, '"')
    .replace(/[\u{2018}\u{2019}\u{201A}]/gu, "'")
    .replace(/[\u{2010}-\u{2015}\u{2212}]/gu, "-")
    .replace(/[*_`>#|~\\]/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}

// Uma evidencia so vale se o trecho (8 a 300 caracteres) esta na pagina, palavra por palavra (forma comparavel).
export function achado(trecho: unknown, paginaNorm: string): boolean {
  if (typeof trecho !== "string") return false;
  const t = trecho.trim();
  if (t.length > 300) return false;
  const n = normalizar(t);
  return n.length >= 8 && paginaNorm.includes(n);
}

// A conferencia em TODOS os niveis (o defeito do estagio D da sonda era olhar so o nivel de cima): percorre o objeto
// inteiro e devolve o caminho de cada no com `trecho` que NAO esta na pagina.
export function trechosNaoAchados(v: unknown, paginaNorm: string, caminho = ""): string[] {
  if (Array.isArray(v)) return v.flatMap((x, i) => trechosNaoAchados(x, paginaNorm, `${caminho}[${i}]`));
  const o = obj(v);
  if (!o) return [];
  const fora: string[] = [];
  if ("trecho" in o && !achado(o.trecho, paginaNorm)) fora.push(caminho || ".");
  for (const [k, x] of Object.entries(o)) if (k !== "trecho") fora.push(...trechosNaoAchados(x, paginaNorm, caminho ? `${caminho}.${k}` : k));
  return fora;
}

// ---------------------------------------------------------------- a decisao: o esquema e a montagem
// M5 do review: o motivo do bom alvo e um CODIGO desta lista (= ob_cx_site_motivos_bom_alvo(), 042e; a 043 confere
// contra o arquivo). Os 3 primeiros vao com "sim", os 4 ultimos com "nao". O texto legivel e do banco
// (ob_cx_site_motivo_legivel, para a planilha da 7.0); a evidencia e o trecho.
export const MOTIVOS_SIM = ["setor_da_oferta", "sinal_da_oferta", "pouca_informacao"];
export const MOTIVOS_NAO = ["concorrente", "contraindicacao_em_todas", "fora_dos_setores", "nao_e_potencial_cliente"];
export const MOTIVOS_BOM_ALVO = [...MOTIVOS_SIM, ...MOTIVOS_NAO];
const SN = ["sim", "nao", "nao_da_para_saber"];
const campo = (valores: string[]) => ({
  type: "object", additionalProperties: false, required: ["valor", "trecho"],
  properties: { valor: { type: "string", enum: valores }, trecho: { type: "string" } },
});
const item = { type: "object", additionalProperties: false, required: ["valor", "trecho"],
  properties: { valor: { type: "string" }, trecho: { type: "string" } } };
export const DECISAO_SCHEMA = {
  type: "object", additionalProperties: false,
  required: ["situacao_leitura", "setor", "vende", "publico", "potencial_cliente", "concorrente", "setor_regulado",
    "ti_propria", "sinais_legado", "paises", "idioma_site", "bom_alvo"],
  properties: {
    situacao_leitura: { type: "string", enum: ["lido", "sem_conteudo", "so_login", "nao_e_o_site_da_empresa"] },
    setor: campo([...SETORES, "nao_da_para_saber"]),
    vende: campo(["produto_proprio", "servico", "ambos", "nao_da_para_saber"]),
    publico: campo(["empresas", "consumidor", "ambos", "nao_da_para_saber"]),
    potencial_cliente: campo(SN),
    concorrente: campo(SN),
    setor_regulado: campo(SN),
    ti_propria: campo(SN),
    sinais_legado: { type: "array", items: item },
    paises: { type: "array", items: item },
    idioma_site: { type: "string" },
    bom_alvo: {
      type: "object", additionalProperties: false, required: ["valor", "motivo", "confianca", "trecho"],
      properties: { valor: { type: "string", enum: ["sim", "nao"] }, motivo: { type: "string", enum: MOTIVOS_BOM_ALVO },
        confianca: { type: "string", enum: ["alta", "media", "baixa"] }, trecho: { type: "string" } },
    },
  },
};

const UNICOS = ["setor", "vende", "publico", "potencial_cliente", "concorrente", "setor_regulado", "ti_propria", "bom_alvo"];
const VALORES: Record<string, string[]> = {
  setor: SETORES, vende: ["produto_proprio", "servico", "ambos"], publico: ["empresas", "consumidor", "ambos"],
  potencial_cliente: ["sim", "nao"], concorrente: ["sim", "nao"], setor_regulado: ["sim", "nao"], ti_propria: ["sim", "nao"],
  bom_alvo: ["sim", "nao"],
};
export const MOTIVO_CONCORRENTE = "concorrente";
// m8: os campos de JUIZO, que exigem trecho de TRECHO_JUIZO_MIN+
export const JUIZO = ["potencial_cliente", "concorrente", "setor_regulado", "bom_alvo"];
const SITUACAO_DO_MODELO: Record<string, string> = {
  sem_conteudo: "sem_conteudo", so_login: "so_login", nao_e_o_site_da_empresa: "nao_e_o_site",
};
const trechoLimpo = (t: unknown) => str(t).replace(/\s+/g, " ").trim();
const cps = (s: string) => [...s].length;

// A coerencia do motivo do bom alvo com os campos gravados (= o fim de ob_cx_site_decisao_erro v3, 045b): true = incoerente.
// "nao" so por motivo VISTO; falta de informacao e "sim" de confianca baixa. 5.0 (decisao 13 da dona, a rede de protecao do
// RF-14): o "nao" de quem e potencial cliente VALE (contraindicacao em todas, fora dos setores) - e aprofunda.
export function bomAlvoIncoerente(d: Record<string, unknown>): boolean {
  const b = obj(d.bom_alvo);
  if (!b) return false;
  const m = str(b.motivo);
  const pot = str(obj(d.potencial_cliente)?.valor);
  return (b.valor === "sim") !== MOTIVOS_SIM.includes(m)
    || (m === "pouca_informacao" && b.confianca !== "baixa")
    || ((m === "concorrente") !== (obj(d.concorrente)?.valor === "sim"))
    || (m === "nao_e_potencial_cliente" && pot !== "nao")
    || ((m === "setor_da_oferta" || m === "fora_dos_setores") && !obj(d.setor));
}

export type Montada =
  | { tipo: "invalida" }
  | { tipo: "situacao"; situacao: string; motivo: string }
  | { tipo: "sem_lastro"; descartados: string[] }
  | { tipo: "decisao"; decisao: Record<string, unknown>; aprofundar: boolean; concorrente: boolean; descartados: string[] };

// Da resposta do modelo para a decisao gravavel (versao 2, o formato que ob_cx_site_decisao_erro confere no banco).
export function montarDecisao(dados: unknown, pagina: string, url: string): Montada {
  const d = obj(dados) ?? {};
  const sit = str(d.situacao_leitura);
  // fora do contrato (situacao que nao existe): resposta ilegivel, nunca uma situacao inventada
  if (sit !== "lido" && !(sit in SITUACAO_DO_MODELO)) return { tipo: "invalida" };
  if (sit !== "lido") return { tipo: "situacao", situacao: SITUACAO_DO_MODELO[sit], motivo: `modelo_${SITUACAO_DO_MODELO[sit]}` };
  const pn = normalizar(pagina);
  const descartados: string[] = [];
  const dec: Record<string, unknown> = { versao: 2 };
  for (const k of UNICOS) {
    const o = obj(d[k]);
    const v = str(o?.valor);
    if (!o || v === "nao_da_para_saber" || (v === "" && k !== "bom_alvo")) { dec[k] = null; if (!o) descartados.push(k); continue; }
    let ok = VALORES[k].includes(v) && achado(o.trecho, pn)
      && (!JUIZO.includes(k) || cps(trechoLimpo(o.trecho)) >= TRECHO_JUIZO_MIN);
    if (ok && k === "bom_alvo") {
      ok = MOTIVOS_BOM_ALVO.includes(str(o.motivo)) && ["alta", "media", "baixa"].includes(str(o.confianca));
    }
    if (!ok) { dec[k] = null; descartados.push(k); continue; }
    dec[k] = k === "bom_alvo"
      ? { valor: v, motivo: str(o.motivo), confianca: str(o.confianca), trecho: trechoLimpo(o.trecho), url }
      : { valor: v, trecho: trechoLimpo(o.trecho), url };
  }
  const lista = (k: string, max: number, valor: (x: string) => string | null) => {
    const brutos = Array.isArray(d[k]) ? d[k] as unknown[] : [];
    const out: Record<string, unknown>[] = [];
    const vistos = new Set<string>();
    let perdeu = !Array.isArray(d[k]);
    for (const b of brutos) {
      const o = obj(b);
      const v = valor(str(o?.valor));
      if (!o || v === null || !achado(o.trecho, pn)) { perdeu = true; continue; }
      if (vistos.has(v) || out.length >= max) continue;
      vistos.add(v);
      out.push({ valor: v, trecho: trechoLimpo(o.trecho), url });
    }
    if (perdeu) descartados.push(k);
    dec[k] = out;
  };
  lista("sinais_legado", 10, (x) => { const t = x.replace(/\s+/g, " ").trim(); return t.length >= 1 && t.length <= 120 ? t : null; });
  lista("paises", 30, (x) => { const t = x.trim().toUpperCase(); return /^[A-Z]{2}$/.test(t) ? t : null; });
  const idi = /^([a-z]{2})(\b|[-_]|$)/i.exec(str(d.idioma_site).trim());
  dec.idioma_site = idi ? idi[1].toLowerCase() : null;

  // a definicao fechada com a dona: concorrente nunca e potencial cliente (nem bom alvo)
  const ajustes: string[] = [];
  const conc = obj(dec.concorrente);
  const ehConcorrente = conc?.valor === "sim";
  if (ehConcorrente) {
    if (obj(dec.potencial_cliente)?.valor === "sim") {
      dec.potencial_cliente = { valor: "nao", trecho: conc!.trecho, url };
      ajustes.push("concorrente_nao_e_cliente");
    }
    // o bom alvo de um concorrente e "nao" pelo motivo concorrente (o validador exige motivo = concorrente <=> concorrente)
    const b = obj(dec.bom_alvo);
    if (b && (b.valor === "sim" || b.motivo !== MOTIVO_CONCORRENTE)) {
      dec.bom_alvo = { valor: "nao", motivo: MOTIVO_CONCORRENTE, confianca: "alta", trecho: conc!.trecho, url };
      if (!ajustes.length) ajustes.push("concorrente_nao_e_cliente");
    }
  }
  // M4/M5: o motivo tem de bater com os campos que FICARAM (um campo descartado pode tirar o chao do motivo): o bom alvo
  // incoerente e descartado - motivo de "nao" num "sim", concorrente sem concorrente, nao_e_potencial_cliente de cliente...
  if (bomAlvoIncoerente(dec)) { dec.bom_alvo = null; descartados.push("bom_alvo"); }
  dec.descartados = [...new Set(descartados)];
  dec.ajustes = ajustes;
  const bom = obj(dec.bom_alvo);
  // sem um bom alvo conferido nao ha decisao (o modelo afirmou e a pagina nao sustenta): sem lastro
  if (!bom) return { tipo: "sem_lastro", descartados: dec.descartados as string[] };
  // RF-14: bom alvo = sim, ou "nao" de confianca baixa - e, desde a 5.0, a REDE DE PROTECAO (decisao 13 da dona): o "nao"
  // de quem e potencial cliente tambem aprofunda (ler mais paginas pode virar a decisao). Concorrente nunca.
  const aprofundar = !ehConcorrente && (bom.valor === "sim"
    || (bom.valor === "nao" && (bom.confianca === "baixa" || obj(dec.potencial_cliente)?.valor === "sim")));
  return { tipo: "decisao", decisao: dec, aprofundar, concorrente: ehConcorrente, descartados: dec.descartados as string[] };
}

// Espelho de ob_cx_site_decisao_erro (042e, v2; 045b, v3 - a rede do RF-14): o MESMO codigo para os mesmos casos (a 043 e a
// 042 rodam a mesma lista).
export function decisaoErro(p: unknown): string | null {
  const d = obj(p);
  if (!d) return "decisao_nao_e_objeto";
  const chaves = ["versao", "setor", "vende", "publico", "potencial_cliente", "concorrente", "setor_regulado", "ti_propria",
    "sinais_legado", "paises", "idioma_site", "bom_alvo", "descartados", "ajustes"];
  const fora = Object.keys(d).filter((k) => !chaves.includes(k)).sort();
  if (fora.length) return "chave_desconhecida:" + fora[0].slice(0, 40);
  const falta = chaves.filter((k) => !(k in d)).sort();
  if (falta.length) return "chave_faltando:" + falta[0];
  // versao 1 = motivo livre (so as linhas de antes da 042e); a edge grava a 2
  if (d.versao !== 1 && d.versao !== 2) return "versao_invalida";
  const v2 = d.versao === 2;
  const iguais = (a: string[], b: string[]) => a.length === b.length && a.every((x, i) => x === b[i]);
  for (const k of UNICOS) {
    const e = d[k];
    if (e === null) continue;
    const o = obj(e);
    if (!o) return "campo_invalido:" + k;
    if (!iguais(Object.keys(o).sort(), k === "bom_alvo" ? ["confianca", "motivo", "trecho", "url", "valor"] : ["trecho", "url", "valor"])) return "chaves_do_campo:" + k;
    if (typeof o.valor !== "string" || !VALORES[k].includes(o.valor)) return "valor_invalido:" + k;
    if (k === "bom_alvo") {
      if (typeof o.motivo !== "string" || (!v2 && (o.motivo.trim().length < 1 || o.motivo.trim().length > 300))
          || (v2 && !MOTIVOS_BOM_ALVO.includes(o.motivo))) return "motivo_invalido";
      if (typeof o.confianca !== "string" || !["alta", "media", "baixa"].includes(o.confianca)) return "confianca_invalida";
    }
  }
  for (const k of ["sinais_legado", "paises"]) {
    const l = d[k];
    if (!Array.isArray(l)) return "lista_invalida:" + k;
    if (l.length > (k === "sinais_legado" ? 10 : 30)) return "lista_longa:" + k;
    for (const it of l) {
      const o = obj(it);
      if (!o || !iguais(Object.keys(o).sort(), ["trecho", "url", "valor"])) return "item_invalido:" + k;
      if (typeof o.valor !== "string" || !(k === "paises" ? /^[A-Z]{2}$/.test(o.valor) : o.valor.trim().length >= 1 && o.valor.trim().length <= 120)) return "valor_invalido:" + k;
    }
    if (k === "paises" && new Set(l.map((x) => (x as Record<string, unknown>).valor)).size !== l.length) return "pais_repetido";
  }
  const evs = [...UNICOS.map((k) => d[k]), ...(d.sinais_legado as unknown[]), ...(d.paises as unknown[])].filter((x) => obj(x));
  for (const e of evs as Record<string, unknown>[]) {
    if (typeof e.trecho !== "string" || [...e.trecho].length < 8 || [...e.trecho].length > 300) return "trecho_invalido";
    if (typeof e.url !== "string" || !/^https?:\/\/\S+$/i.test(e.url) || [...e.url].length > 500) return "url_invalida";
  }
  if (v2) {
    for (const k of JUIZO) {
      const o = obj(d[k]);
      if (o && cps(str(o.trecho)) < TRECHO_JUIZO_MIN) return "trecho_curto:" + k;
    }
  }
  if (!(d.idioma_site === null || (typeof d.idioma_site === "string" && /^[a-z]{2}$/.test(d.idioma_site)))) return "idioma_invalido";
  const fechada = (l: unknown, ok: string[]) => Array.isArray(l) && l.every((x) => typeof x === "string" && ok.includes(x)) && new Set(l).size === l.length;
  if (!fechada(d.descartados, [...UNICOS, "sinais_legado", "paises"])) return "descartados_invalido";
  if (!fechada(d.ajustes, ["concorrente_nao_e_cliente"])) return "ajustes_invalido";
  if (obj(d.concorrente)?.valor === "sim" && (obj(d.potencial_cliente)?.valor === "sim" || obj(d.bom_alvo)?.valor === "sim")) return "concorrente_como_cliente";
  if (v2 && bomAlvoIncoerente(d)) return "motivo_incoerente";
  return null;
}

// ---------------------------------------------------------------- o endereco (a resolucao do "site" do cadastro)
// Versionadas no codigo, com teste (techspec). Sufixo de dominio: "x.gupy.io" casa com "gupy.io".
export const PLATAFORMAS_VAGAS = ["gupy.io", "inhire.com.br", "inhire.app", "rhgestor.com.br", "infojobs.com.br",
  "pandape.com.br", "solides.com", "solides.jobs", "kenoby.com", "lever.co", "greenhouse.io", "workable.com",
  "recrutei.com.br", "abler.com.br", "99jobs.com", "vagas.com.br", "catho.com.br", "trampos.co", "breezy.hr",
  "bamboohr.com", "smartrecruiters.com", "myworkdayjobs.com", "jobvite.com", "icims.com", "taleo.net", "ashbyhq.com",
  "teamtailor.com", "recruitee.com", "personio.de", "jobs.personio.de", "pinpointhq.com", "glassdoor.com", "indeed.com",
  "kombo.com.br", "jobconvo.com", "quickin.io", "factorialhr.com"];
export const PLATAFORMAS_SEM_SITE = ["linktr.ee", "linkin.bio", "beacons.ai", "lnk.bio", "bio.link", "campsite.bio",
  "taplink.cc", "linkr.bio", "instagram.com", "facebook.com", "fb.com", "linkedin.com", "twitter.com", "x.com",
  "youtube.com", "youtu.be", "tiktok.com", "wa.me", "whatsapp.com", "t.me", "medium.com", "hotmart.app"];
export const ENCURTADORES = ["bit.ly", "tinyurl.com", "goo.gl", "ow.ly", "t.co", "buff.ly", "rebrand.ly", "cutt.ly",
  "is.gd", "lnkd.in", "shorturl.at", "tiny.cc", "rb.gy"];
// caminho ou subdominio de VAGAS da propria empresa: le-se a raiz do dominio dela
const CAMINHO_VAGAS = /(^|\/)(carreiras?|careers?|jobs?|vagas?|trabalhe[-_]?conosco|work[-_]with[-_]us|join[-_]us|talentos|oportunidades|empregos)(\/|$|[-_.])/i;
const SUB_VAGAS = /^(carreiras?|careers?|jobs?|vagas?|trabalheconosco|talentos|recrutamento|rh|empregos)$/i;
// M3: a raiz de idioma (/, /pt-br/, /en, /br/en) fica como esta; o redirecionamento que cai em qualquer outro caminho le a
// raiz do destino
export const RAIZ_IDIOMA = /^(\/[a-z]{2}([-_][a-z]{2})?){0,2}\/?$/i;
// m6: nunca IP literal, localhost ou nome interno - no cadastro e em TODO salto (da pagina e do robots.txt)
const NOME_INTERNO = /(^|\.)(localhost|local|internal|intranet|lan|corp|home|arpa|test|invalid)$/;
// sufixos publicos de 2 niveis comuns ("com.br"): nunca a "raiz" nem o "dominio" de ninguem
const SUFIXO2 = /^(com|net|org|gov|edu|co|ind|adv|eng|art|nom|ltd|plc|ac)\.[a-z]{2}$/;

const casa = (host: string, lista: string[]) => lista.some((d) => host === d || host.endsWith("." + d));

// Host aceitavel para uma chamada nossa: nome de dominio com TLD de letras (ou IDN), nunca IP, localhost ou interno.
// (Resolucao de DNS para IP privado - rebinding - nao e conferida: limite registrado no README.)
export function hostValido(host: string): boolean {
  return /^[a-z0-9-]+(\.[a-z0-9-]+)*\.([a-z]{2,}|xn--[a-z0-9-]+)$/.test(host) && !NOME_INTERNO.test(host);
}
// O dominio "da empresa" (aproximado: o rotulo antes do sufixo, com os sufixos de 2 niveis comuns): go.fidelity.com e
// www.fidelity.com sao o mesmo; faurecia.com e forvia.com nao (m11: redirecionado).
export function dominioBase(host: string): string {
  const l = host.split(".");
  return l.slice(-(l.length >= 3 && SUFIXO2.test(l.slice(-2).join(".")) ? 3 : 2)).join(".");
}

// O "site" do cadastro como URL utilizavel (ou null): esquema faltando vira https; so http/https; host valido.
export function normalizarUrl(bruto: unknown): URL | null {
  let s = str(bruto).trim();
  if (!s) return null;
  if (!/^[a-z][a-z0-9+.-]*:\/\//i.test(s)) s = "https://" + s.replace(/^\/+/, "");
  let u: URL;
  try { u = new URL(s); } catch { return null; }
  if (u.protocol !== "http:" && u.protocol !== "https:") return null;
  if (u.username || u.password) return null;
  u.hostname = u.hostname.toLowerCase().replace(/\.$/, "");
  if (!hostValido(u.hostname)) return null;
  // o LinkedIn embrulha o link do cadastro: /redir/suspicious-page?url=<o link de verdade>
  if (casa(u.hostname, ["linkedin.com"]) && u.pathname.startsWith("/redir/") && u.searchParams.get("url")) {
    return normalizarUrl(u.searchParams.get("url"));
  }
  return u;
}
// M3: o endereco que se LE e se grava vai sem query string nem fragmento (rastreio inclusive: utm, ccsource...)
export function semQuery(u: URL): URL {
  const x = new URL(u.href);
  x.search = "";
  x.hash = "";
  return x;
}
const normNome = (s: string) => s.normalize("NFD").replace(/[\u{0300}-\u{036f}]/gu, "").toLowerCase().replace(/[^a-z0-9]/g, "");
// m9: a empresa que E a plataforma (Gupy com gupy.io, Catho com catho.com.br): o site e dela - le-se. Vale so o dominio
// da plataforma (ou www.), nunca a pagina de um cliente nela (jobs.solides.com/spacecom), e a marca tem 4+ caracteres.
export function ehAPropriaPlataforma(host: string, lista: string[], nomes: string[]): boolean {
  const d = lista.find((x) => host === x || host === "www." + x);
  if (!d) return false;
  const l = d.split(".");
  const marca = l[l.length - (l.length >= 3 && SUFIXO2.test(l.slice(-2).join(".")) ? 3 : 2)];
  return marca.length >= 4 && nomes.map(normNome).some((n) => n.startsWith(marca));
}
export type Classe = { situacao: "so_vagas_de_terceiros" | "sem_site"; motivo: string } | null;
export function classificarHost(host: string, nomes: string[] = []): Classe {
  if (casa(host, PLATAFORMAS_VAGAS) && !ehAPropriaPlataforma(host, PLATAFORMAS_VAGAS, nomes)) {
    return { situacao: "so_vagas_de_terceiros", motivo: "vagas_de_terceiros" };
  }
  if (casa(host, PLATAFORMAS_SEM_SITE) && !ehAPropriaPlataforma(host, PLATAFORMAS_SEM_SITE, nomes)) {
    return { situacao: "sem_site", motivo: "rede_social_ou_agregador" };
  }
  if (casa(host, ENCURTADORES)) return { situacao: "sem_site", motivo: "encurtador_sem_destino" };
  return null;
}
// A raiz do dominio da PROPRIA empresa quando o destino e uma pagina ou um subdominio de vagas; senao, null.
export function raizSeVagas(u: URL): URL | null {
  const labels = u.hostname.split(".");
  if (labels.length >= 3 && SUB_VAGAS.test(labels[0])) {
    const resto = labels.slice(1);
    // nunca a raiz de um sufixo publico ("com.br"): o resto precisa de um rotulo alem do sufixo
    if (resto.length >= (SUFIXO2.test(resto.slice(-2).join(".")) ? 3 : 2)) return new URL(`${u.protocol}//${resto.join(".")}/`);
  }
  if (CAMINHO_VAGAS.test(u.pathname)) return new URL(`${u.protocol}//${u.host}/`);
  return null;
}

// O que se confere ANTES de cada GET numa origem (m3): o robots.txt dela. Fim = nao seguir (bloqueado_robots,
// robots_inalcancavel, ou a falha do provedor); "parar" = o salto caiu numa plataforma (nao se segue nem se le).
export type Antes = (u: URL) => Promise<Fim | "parar" | null>;
type Seguido = { url: URL; saltos: number; erro: string | null; parada: Fim | null };

// Segue ate MAX_REDIRECTS redirecionamentos (GET, o corpo nao interessa), com o robots conferido ANTES de cada GET e o
// host de cada salto validado (m6). Falha de rede: fica o ultimo endereco conhecido (o provedor tenta ler mesmo assim -
// a Sisprime abriu pelo provedor com erro de TLS do nosso lado).
async function seguir(c: Ctx, inicio: URL, antes: Antes): Promise<Seguido> {
  let u = inicio;
  for (let i = 0; i <= MAX_REDIRECTS; i++) {
    let a = await antes(u);
    // o robots proibe so a QUERY (ex.: NextAge, "Disallow: /*?utm_" com o utm no cadastro): a pagina que se le vai sem
    // ela (M3), entao se segue o endereco sem a query - pedido a esse endereco, que o robots permite
    if (a && a !== "parar" && a.desfecho === "concluido" && a.situacao === "bloqueado_robots" && u.search) {
      const sq = semQuery(u);
      if (!(await antes(sq))) { u = sq; a = null; }
    }
    if (a === "parar") return { url: u, saltos: i, erro: null, parada: null };
    if (a) return { url: u, saltos: i, erro: null, parada: a };
    const t = Math.min(DESTINO_MS, resta(c));
    if (t < CHAMADA_MIN_MS) return { url: u, saltos: i, erro: "sem_tempo", parada: null };
    let r: Response;
    try {
      r = await fetch(u.href, { method: "GET", redirect: "manual", headers: { "User-Agent": UA }, signal: AbortSignal.timeout(t) });
    } catch (e) {
      // 9.0: a rede do leitor local recusou o IP (rede interna, loopback, link-local - rede.mjs)
      return { url: u, saltos: i, erro: (e as { name?: string })?.name === "DestinoInterno" ? "destino_interno" : "rede", parada: null };
    }
    try { await r.body?.cancel(); } catch { /* o corpo nao interessa */ }
    const loc = r.headers.get("location");
    if (r.status >= 300 && r.status < 400 && loc && i < MAX_REDIRECTS) {
      let prox: URL;
      try { prox = new URL(loc, u); } catch { return { url: u, saltos: i, erro: "location_invalido", parada: null }; }
      if (prox.protocol !== "http:" && prox.protocol !== "https:") return { url: u, saltos: i, erro: "location_invalido", parada: null };
      prox.hostname = prox.hostname.toLowerCase().replace(/\.$/, "");
      if (!hostValido(prox.hostname)) return { url: u, saltos: i, erro: "destino_interno", parada: null };
      u = prox;
      continue;
    }
    return { url: u, saltos: i, erro: null, parada: null };
  }
  return { url: u, saltos: MAX_REDIRECTS, erro: "redirecionamentos_demais", parada: null };
}

export type Endereco =
  | { tipo: "ler"; url: string; redirecionado: boolean }
  | { tipo: "sem"; situacao: string; motivo: string; url: string | null }
  | { tipo: "parada"; f: Fim; url: string; redirecionado: boolean };

export async function resolverEndereco(c: Ctx, cadastro: unknown, antes: Antes, nomes: string[] = []): Promise<Endereco> {
  const u0 = normalizarUrl(cadastro);
  if (!u0) return { tipo: "sem", situacao: "sem_site", motivo: str(cadastro).trim() ? "url_invalida" : "sem_site_no_cadastro", url: null };
  const classe = (h: string) => classificarHost(h, nomes);
  const c0 = classe(u0.hostname);
  // agregador, rede social e plataforma de vagas: nada a seguir (o encurtador e seguido)
  if (c0 && c0.motivo !== "encurtador_sem_destino") return { tipo: "sem", situacao: c0.situacao, motivo: c0.motivo, url: null };
  // o salto que cai numa plataforma para ali, sem robots nem GET nela; o encurtador conhecido nao precisa de robots (nao
  // e a pagina)
  const antesDoSalto: Antes = async (u) => {
    const k = classe(u.hostname);
    if (k && k.motivo !== "encurtador_sem_destino") return "parar";
    return k ? null : antes(u);
  };
  // m11: levou a OUTRO dominio (aquisicao: faurecia -> forvia); o encurtador nao conta como o dominio de origem
  const redir = (u: URL) => !casa(u0.hostname, ENCURTADORES) && dominioBase(u0.hostname) !== dominioBase(u.hostname);
  const fim = (s: Seguido): Endereco | null => {
    if (s.parada) return { tipo: "parada", f: s.parada, url: semQuery(s.url).href, redirecionado: redir(s.url) };
    if (s.erro === "destino_interno") return { tipo: "sem", situacao: "fora_do_ar", motivo: "destino_interno", url: null };
    const k = classe(s.url.hostname);
    return k ? { tipo: "sem", situacao: k.situacao, motivo: k.motivo, url: null } : null;
  };
  const s1 = await seguir(c, u0, antesDoSalto);
  const f1 = fim(s1);
  if (f1) return f1;
  const u1 = semQuery(s1.url);
  // M3: a HOME E A RAIZ - pagina/subdominio de vagas da propria empresa, ou um redirecionamento que caiu numa pagina
  // interna (go.fidelity.com/LIterms -> /social-media/linkedin): a raiz do destino, seguida de novo
  const raiz = raizSeVagas(u1) ?? (s1.saltos > 0 && !RAIZ_IDIOMA.test(u1.pathname) ? new URL(u1.origin + "/") : null);
  if (!raiz) return { tipo: "ler", url: u1.href, redirecionado: redir(u1) };
  const s2 = await seguir(c, raiz, antesDoSalto);
  const f2 = fim(s2);
  if (f2) return f2;
  const u2 = semQuery(s2.url);
  return { tipo: "ler", url: u2.href, redirecionado: redir(u2) };
}

// ---------------------------------------------------------------- robots.txt (RFC 9309, grupo "*")
export type RegraRobots = { allow: boolean; p: string };
// Linhas user-agent seguidas formam um grupo; o grupo termina na primeira user-agent depois de uma regra; varios grupos
// "*" se juntam. Diretiva desconhecida (sitemap, host) nao fecha grupo. Regra vazia e ignorada. BOM e comentario fora.
// diretivas = linhas com uma diretiva conhecida; coladas = linhas com OUTRA diretiva no valor ("User-agent: * Disallow: /")
export function parseRobots(txt: string): { regras: RegraRobots[]; crawlDelay: number | null; diretivas: number; coladas: number } {
  const regras: RegraRobots[] = [];
  let agentes: string[] = [];
  let emRegras = false;
  let crawlDelay: number | null = null;
  let diretivas = 0, coladas = 0;
  for (const raw of txt.replace(/^\u{FEFF}/u, "").split(/\r\n|\r|\n/)) {
    const l = raw.replace(/#.*/, "").trim();
    const m = /^([A-Za-z-]+)\s*:\s*(.*)$/.exec(l);
    if (!m) continue;
    const k = m[1].toLowerCase(), val = m[2].trim();
    if (["user-agent", "allow", "disallow", "sitemap", "crawl-delay", "host", "clean-param"].includes(k)) diretivas++;
    if (/(^|\s)(user-agent|allow|disallow)\s*:/i.test(val)) coladas++;
    if (k === "user-agent") {
      if (emRegras) { agentes = []; emRegras = false; }
      agentes.push(val.toLowerCase());
    } else if (k === "allow" || k === "disallow") {
      emRegras = true;
      if (agentes.includes("*") && val) regras.push({ allow: k === "allow", p: val });
    } else if (k === "crawl-delay" && agentes.includes("*")) {
      const n = Number(val);
      if (Number.isFinite(n) && n >= 0) crawlDelay = n;
    }
  }
  return { regras, crawlDelay, diretivas, coladas };
}
// m4 do review: o robots.txt lido pelo PROVEDOR (Markdown) falha FECHADO - com texto e sem nenhuma diretiva legivel, ou
// com diretivas coladas numa linha so ("User-agent: * Disallow: /"), nao da para saber o que ele proibe. Vazio = libera
// (o arquivo vazio nao proibe nada).
export function robotsIlegivel(txt: string, p: { diretivas: number; coladas: number }): boolean {
  return txt.trim() !== "" && (p.diretivas === 0 || p.coladas > 0);
}
const esc = (x: string) => x.replace(/[.+?^${}()|[\]\\]/g, "\\$&");
// A regra mais longa que casa vence; no empate, Allow (a menos restritiva). Curinga "*" e "$" no fim. /robots.txt
// e sempre permitido.
export function permitido(caminho: string, regras: RegraRobots[]): boolean {
  if (caminho === "/robots.txt") return true;
  let melhor: RegraRobots | null = null;
  for (const r of regras) {
    let p = r.p;
    const fim = p.endsWith("$");
    if (fim) p = p.slice(0, -1);
    const re = new RegExp("^" + p.split("*").map(esc).join(".*") + (fim ? "$" : ""));
    if (!re.test(caminho)) continue;
    if (!melhor || r.p.length > melhor.p.length || (r.p.length === melhor.p.length && r.allow)) melhor = r;
  }
  return !melhor || melhor.allow;
}
export const caminhoDe = (u: string) => { const x = new URL(u); return (x.pathname || "/") + x.search; };

// O texto que o provedor devolve do robots.txt vem em Markdown: tira cerca de codigo e os escapes.
// m4 do review: o provedor pode devolver o arquivo com as linhas COLADAS num paragrafo so (a Sisprime veio assim na
// releitura: "User-agent: * Disallow: /wp-admin/ Allow: ... Sitemap: ..."). As diretivas sao de linha e o valor delas nao
// tem espaco, entao cada diretiva conhecida precedida de espaco volta a comecar uma linha - "User-agent: * Disallow: /"
// vira as duas regras (proibe), nunca um user-agent "* disallow: /" que liberaria tudo.
export function robotsDoMarkdown(md: string): string {
  return md.split(/\r?\n/).filter((l) => !/^\s*```/.test(l)).join("\n").replace(/\\([\\`*_{}[\]()#+\-.!|<>~$])/g, "$1")
    .replace(/[ \t]+(?=(?:user-agent|allow|disallow|sitemap|crawl-delay|host|clean-param)\s*:)/gi, "\n");
}

async function lerAte(r: Response, max: number): Promise<string> {
  if (!r.body) return "";
  const reader = r.body.getReader();
  const partes: Uint8Array[] = [];
  let n = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    partes.push(value);
    n += value.length;
    if (n >= max) { try { await reader.cancel(); } catch { /* ok */ } break; }
  }
  const tudo = new Uint8Array(Math.min(n, max));
  let o = 0;
  for (const p of partes) { const k = Math.min(p.length, tudo.length - o); tudo.set(p.subarray(0, k), o); o += k; if (o >= tudo.length) break; }
  return new TextDecoder("utf-8", { fatal: false }).decode(tudo);
}

type Robots = { kind: "ok"; regras: RegraRobots[]; crawlDelay: number | null; via: "direto" | "provedor" | "4xx" }
  | { kind: "inalcancavel"; motivo: string } | { kind: "falha"; f: Fim };

// ---------------------------------------------------------------- crawl4ai
type C4Resp = { kind: "ok"; status: number; body: Record<string, unknown>; creditos: number; desconhecido: boolean; saldo: string | null; ms: number }
  | { kind: "http"; status: number; body: Record<string, unknown>; creditos: number; ms: number }
  | { kind: "rede" | "silencio" | "json_invalido" | "sem_tempo" | "parado"; status?: number; creditos: number; ms: number };

// Toda leitura passa aqui: chave no HEADER, ritmo do plano, timeout cortado ate o prazo. m15 do review: o tempo e
// conferido ANTES de reservar a vez - ela so e reservada se, na hora dela, couberem CHAMADA_MIN_MS e o que vem depois
// (`depois`: a IA, na home). Com o disjuntor caido (c.parado), nada e pedido.
async function c4Scrape(c: Ctx, url: string, maxMs: number, depois: number, comLinks = false, marca?: Marca): Promise<C4Resp> {
  if (c.parado) return { kind: "parado", creditos: 0, ms: 0 };
  const limite = c.prazo - depois - CHAMADA_MIN_MS;
  if (!(await c.ritmo.vez(limite))) {
    // review M3 da 5.0: com o poll INTEIRO (o job comecando no inicio e o ritmo livre) a vez caberia? O tempo do proprio
    // job ate aqui contra o que ela deixa (limite - t0 = PRAZO_MS - depois - CHAMADA_MIN_MS)
    if (marca) marca.naoCabe = c.now() - marca.inicio > limite - c.t0;
    return { kind: "sem_tempo", creditos: 0, ms: 0 };
  }
  // o disjuntor pode ter caido enquanto esta faixa esperava a vez
  if (c.parado) return { kind: "parado", creditos: 0, ms: 0 };
  const t0 = c.now();
  const t = Math.min(maxMs, c.prazo - depois - c.now());
  if (t < CHAMADA_MIN_MS) return { kind: "sem_tempo", creditos: 0, ms: 0 };
  let r: Response;
  let txt: string;
  try {
    r = await fetch(C4 + "/scrape", {
      method: "POST",
      headers: { Authorization: `Bearer ${c.c4key}`, "Content-Type": "application/json" },
      body: JSON.stringify({ url, format: "md", ...(comLinks ? { parse: { links: true } } : {}) }),
      signal: AbortSignal.timeout(t),
    });
    txt = await r.text();
  } catch (e) {
    const nome = (e as { name?: string })?.name ?? "";
    return { kind: nome === "TimeoutError" || nome === "AbortError" ? "silencio" : "rede", creditos: 0, ms: c.now() - t0 };
  }
  const custoH = r.headers.get("x-c4-cost");
  const cred = custoH !== null && Number.isFinite(Number(custoH)) && Number(custoH) >= 0 ? Number(custoH) : null;
  const saldo = r.headers.get("x-c4-balance");
  if (saldo !== null) c.saldo = saldo;
  let body: Record<string, unknown> | null = null;
  try { body = obj(JSON.parse(txt)); } catch { body = null; }
  const ms = c.now() - t0;
  if (r.ok && body && body.ok !== false) {
    return { kind: "ok", status: r.status, body, creditos: cred ?? CREDITOS_DESCONHECIDOS, desconhecido: cred === null, saldo, ms };
  }
  if (r.ok && !body) return { kind: "json_invalido", status: r.status, creditos: cred ?? CREDITOS_DESCONHECIDOS, ms };
  // erro do provedor: "nenhum destes e cobrado" (doc) - vale o header quando vem
  return { kind: "http", status: r.ok ? 502 : r.status, body: body ?? {}, creditos: cred ?? 0, ms };
}

// O texto de erro do crawl4ai: error + reason + message (nunca texto de pagina)
const motivoC4 = (b: Record<string, unknown>) => `${str(b.error)} ${str(b.reason)} ${str(b.message)}`.toLowerCase();

type Fim = { desfecho: "retentar" | "configuracao" | "falhou"; motivo: string } | { desfecho: "concluido"; situacao: string; motivo: string };

// A natureza de uma resposta de erro do crawl4ai (RF-24). M1 do review: 403 e 502 so viram SITUACAO da empresa com o
// CODIGO do provedor (blocked, login-wall, no-answer, origin-error); sem ele, e o provedor ou a conta - nunca a empresa.
export function classificarC4(status: number, body: Record<string, unknown>): Fim | { origem: number } {
  // 9.0: o servidor local responde com um codigo seu (leitor_*): o destino interno e da empresa (fora do ar); o leitor
  // quebrado e configuracao (para tudo); o 429 de um site e passageiro (o servidor segurou o site e a fila recua)
  const lc = /^leitor_[a-z0-9_]{1,40}$/.exec(str(body.error))?.[0];
  if (lc) {
    if (lc === "leitor_destino_interno") return { desfecho: "concluido", situacao: "fora_do_ar", motivo: "destino_interno" };
    return LEITOR_CONFIG.includes(lc) || !LEITOR_PASSAGEIRO.includes(lc) ? { desfecho: "configuracao", motivo: lc } : { desfecho: "retentar", motivo: lc };
  }
  const m = motivoC4(body);
  if (status === 402) {
    const e = /(no_credit|plan_cap|spend_cap)/.exec(m);
    return { desfecho: "configuracao", motivo: e ? e[1] : "no_credit" };
  }
  if (status === 401) return { desfecho: "configuracao", motivo: "crawl4ai_chave_recusada" };
  if (status === 403) {
    if (/login[-_ ]?wall/.test(m)) return { desfecho: "concluido", situacao: "so_login", motivo: "login_wall" };
    if (/\bblocked\b/.test(m)) return { desfecho: "concluido", situacao: "bloqueado", motivo: "blocked" };
    // a chave sem acesso, ou um WAF na frente do provedor: a CONTA, igual para todas as empresas - para tudo e avisa
    return { desfecho: "configuracao", motivo: "crawl4ai_403" };
  }
  if (status === 429) return { desfecho: "retentar", motivo: "crawl4ai_429" };
  if (status === 503) return { desfecho: "retentar", motivo: "crawl4ai_busy" };
  if (status === 502) {
    if (/origin[-_ ]?error/.test(m) || typeof body.origin_status === "number") {
      const n = Number(body.origin_status ?? (/origin[-_ ]?error:(\d{3})/.exec(m)?.[1] ?? NaN));
      return { origem: Number.isFinite(n) ? n : 0 };
    }
    if (/no[-_ ]?answer/.test(m)) return { desfecho: "concluido", situacao: "fora_do_ar", motivo: /empty/.test(m) ? "no_answer_empty" : "no_answer" };
    // 502 sem o codigo do provedor (gateway na frente dele, upstream_timeout, corpo HTML): passageiro
    return { desfecho: "retentar", motivo: "crawl4ai_502" };
  }
  if (status >= 500) return { desfecho: "retentar", motivo: "crawl4ai_5xx" };
  return { desfecho: "falhou", motivo: `crawl4ai_${status}` };
}

// ---------------------------------------------------------------- OpenRouter
// O 404/400/503 do OpenRouter tem tres causas e so a mensagem diz qual (memoria do projeto, 15/10).
export function classifyOpenRouter(status: number, msg = ""): string {
  if (status === 403 && /moderat|flagged|guardrail|\[reasons\]/i.test(msg)) return "moderacao";
  if (status === 401 || status === 403) return "chave_recusada";
  if (status === 402) return "sem_credito";
  if ((status === 404 || status === 400) && /data.?(policy|collection)|privacy|zdr/i.test(msg)) return "politica_de_dados";
  if ((status === 404 || status === 400) && /parameter|structured|response.?format|json.?schema/i.test(msg)) return "parametros_nao_suportados";
  if (status === 404) return "modelo_indisponivel";
  if (status === 408) return "openrouter_sem_resposta";
  if (status === 429) return "http_429";
  if (status === 503 && /routing requirements|no available model provider/i.test(msg)) {
    return /data|privacy|zdr/i.test(msg) ? "politica_de_dados" : "parametros_nao_suportados";
  }
  if (status >= 500) return "http_5xx";
  return "pedido_recusado";
}
// M2 do review: o que NAO depende da pagina - o estado do roteador ou da conta, igual para todas as empresas - e
// CONFIGURACAO (para tudo e avisa, o disjuntor): chave, credito, parametros/politica/modelo (404/400) e o 503 de
// roteamento (classifyOpenRouter o nomeia como parametros_nao_suportados/politica_de_dados).
export const IA_CONFIG = new Set(["chave_recusada", "sem_credito", "parametros_nao_suportados", "politica_de_dados", "modelo_indisponivel", ...CLAUDE_CONFIG]);
const IA_TRANSITORIO = new Set(["http_429", "http_5xx", "openrouter_sem_resposta", "falha_de_rede", ...CLAUDE_PASSAGEIRO]);
// 9.0: o motivo da IA como vai ao resultado - o do claude ja vem com o prefixo; o do OpenRouter ganha o dele
const prefixoIA = (m: string) => (/^(openrouter|claude)_/.test(m) ? m : `openrouter_${m}`);

type Cfg = { model: string; temperature: number | null; prompt: string };
// m2 do review: os tokens de cada chamada (usage), para medir de onde vem o custo
type Tokens = { tokens_entrada?: number; tokens_saida?: number; tokens_raciocinio?: number; equivalente_api_usd?: number };
type IA = { kind: "ok"; conteudo: string; modelo: string; custo: number; estimado: boolean; cortada: boolean; status: number; ms: number; tokens: Tokens }
  | { kind: "erro"; motivo: string; status?: number; custo: number; ms: number; tokens: Tokens };

// Os parametros do pedido (a 3.3 testou json_schema strict + require_parameters no jev numa chamada real).
// SEM provider.data_collection (decisao da dona: so esta chamada, que le pagina publica de empresa).
export function corpoIA(cfg: Cfg, conteudo: string) {
  return {
    model: cfg.model,
    ...(cfg.temperature === null ? {} : { temperature: cfg.temperature }),
    max_tokens: MAX_TOKENS_IA,
    ...(RACIOCINIO ? { reasoning: RACIOCINIO } : {}),
    messages: [{ role: "user", content: conteudo }],
    response_format: { type: "json_schema", json_schema: { name: "decisao_home", strict: true, schema: DECISAO_SCHEMA } },
    provider: { require_parameters: true },
    usage: { include: true },
  };
}

const inteiro = (x: unknown) => (typeof x === "number" && Number.isInteger(x) && x >= 0 && x <= 10_000_000 ? x : undefined);
export function tokensDe(u: Record<string, unknown> | null): Tokens {
  const t: Tokens = {};
  const e = inteiro(u?.prompt_tokens), s = inteiro(u?.completion_tokens), r = inteiro(obj(u?.completion_tokens_details)?.reasoning_tokens);
  if (e !== undefined) t.tokens_entrada = e;
  if (s !== undefined) t.tokens_saida = s;
  if (r !== undefined) t.tokens_raciocinio = r;
  // 9.0: o equivalente em API que o adaptador do claude -p informa (o total_cost_usd): mede a cota, nao e cobrado
  const q = u?.equivalente_api_usd;
  if (typeof q === "number" && Number.isFinite(q) && q >= 0 && q <= 1000) t.equivalente_api_usd = q;
  return t;
}

// corpo: o pedido (corpoIA na home, corpoDeep no resumo); teto: o timeout; estimado: o custo de quando nao se sabe
async function chamarIA(c: Ctx, corpo: Record<string, unknown>, teto: number, estimado: number): Promise<IA> {
  const t0 = c.now();
  const t = Math.min(teto, c.prazo - c.now());
  let r: Response;
  let txt: string;
  try {
    r = await fetch(OPENROUTER, {
      method: "POST",
      headers: { Authorization: `Bearer ${c.orkey}`, "Content-Type": "application/json",
        "HTTP-Referer": "https://outboundmachine.luby.com.br", "X-Title": "Luby Outbound Machine" },
      body: JSON.stringify(corpo),
      signal: AbortSignal.timeout(Math.max(t, 1)),
    });
    txt = await r.text();
  } catch (e) {
    const nome = (e as { name?: string })?.name ?? "";
    // silencio depois de enviado: o pedido nao-streaming e cobrado mesmo abortado - custo estimado pelo teto, nunca zero
    return nome === "TimeoutError" || nome === "AbortError"
      ? { kind: "erro", motivo: "openrouter_sem_resposta", custo: estimado, ms: c.now() - t0, tokens: {} }
      : { kind: "erro", motivo: "falha_de_rede", custo: 0, ms: c.now() - t0, tokens: {} };
  }
  const ms = c.now() - t0;
  if (!r.ok) {
    let msg = "", cod = "";
    try { const er = obj(obj(JSON.parse(txt))?.error); msg = str(er?.message) + (obj(er?.metadata)?.reasons ? " [reasons]" : ""); cod = str(er?.code); } catch { msg = ""; }
    // 9.0: o adaptador do claude -p diz o motivo pelo codigo (lista fechada); o resto, pela regra do OpenRouter
    const mo = CLAUDE_CONFIG.includes(cod) || CLAUDE_PASSAGEIRO.includes(cod) ? cod : classifyOpenRouter(r.status, msg.slice(0, 300));
    return { kind: "erro", motivo: mo, status: r.status, custo: 0, ms, tokens: {} };
  }
  let d: Record<string, unknown> | null = null;
  try { d = obj(JSON.parse(txt)); } catch { d = null; }
  const u = obj(d?.usage);
  const custoReal = typeof u?.cost === "number" && Number.isFinite(u.cost) && u.cost >= 0 ? u.cost : null;
  const ch = Array.isArray(d?.choices) ? (d!.choices as unknown[]) : [];
  if (!d || ch.length === 0) {
    // 200 sem choices: erro durante a geracao (pode ter sido cobrado) - pago, estimado
    return { kind: "erro", motivo: "resposta_inesperada", status: r.status, custo: custoReal ?? estimado, ms, tokens: tokensDe(u) };
  }
  const m0 = obj(ch[0]);
  const conteudoR = str(obj(m0?.message)?.content);
  const fim = str(m0?.finish_reason);
  return {
    kind: "ok", conteudo: conteudoR, modelo: (str(d.model) || str(corpo.model)).slice(0, 100),
    custo: custoReal ?? estimado, estimado: custoReal === null,
    // parou pelo limite de saida: a resposta veio cortada (vazia ou JSON pela metade) - nomeado, nao "json_invalido"
    cortada: fim === "length", status: r.status, ms, tokens: tokensDe(u),
  };
}

export function lerResposta(bruto: string): Record<string, unknown> | null {
  const limpo = bruto.trim().replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "");
  // nunca logar o erro do parser: o V8 cita um pedaco da entrada na mensagem (memoria do projeto)
  try { return obj(JSON.parse(limpo)); } catch { return null; }
}

// Troca de marcadores em UMA passada: o que entra (pagina, cadastro) nunca e relido como marcador.
export function preencher(prompt: string, vals: Record<string, string>): string {
  return prompt.replace(/\{\{(\w+)\}\}/g, (m, k: string) => (Object.prototype.hasOwnProperty.call(vals, k) ? vals[k] : m));
}

// O catalogo ATIVO no formato 2, para o marcador {{ofertas}}. Na home SEM os sinais (a decisao e geral); no deep, a
// aderencia e POR oferta: vao os sinais que se veem na empresa ou no site (os do perfil da pessoa sao da nota).
export function textoOfertas(linhas: Record<string, unknown>[], sinais = false): string {
  return JSON.stringify(linhas.map((o) => ({
    id: o.id, nome: o.name, o_que_resolve: o.resolve, setores: o.setores, mercados: o.mercados,
    porte_minimo_funcionarios_por_mercado: o.porte_minimo, contraindicacoes: o.contraindicacoes,
    ...(sinais ? { sinais: (Array.isArray(o.sinais_v2) ? o.sinais_v2 : []).filter((s) => obj(s)?.onde !== "perfil") } : {}),
  })), null, 1);
}
export function textoCadastro(cad: unknown): string {
  const c = obj(cad) ?? {};
  return JSON.stringify({ nome: c.name ?? null, setor_no_linkedin: c.industry ?? null, funcionarios: c.employee_count ?? null,
    faixa_de_funcionarios: c.employee_count_range ?? null, sede: c.hq_location ?? null }, null, 1);
}

// ---------------------------------------------------------------- banco
// supabase-js NAO lanca em erro de PostgREST: devolve {data:null, error}. Mesma regra das outras edges da feature.
export function rpcFailure(error: { code?: string; message?: string } | null | undefined): Falha {
  const code = String(error?.code ?? "");
  const msg = String(error?.message ?? "");
  const m = /^([a-z0-9_]+):/.exec(msg);
  if (code === "22023" && m) return { motivo: m[1] in FALHAS ? m[1] : "recusa_do_banco", detalhe: { codigo: m[1] } };
  if (/^PGRST00[0-3]$/.test(code)) return { motivo: "db_indisponivel", detalhe: { codigo: code } };
  if (/^PGRST/.test(code)) return { motivo: "db_erro", detalhe: { codigo: code } };
  if (/^[0-9A-Z]{5}$/.test(code) && !["57014", "55P03", "40001", "40P01", "53300", "57P01", "08000", "08003", "08006"].includes(code)) {
    return { motivo: "db_erro", detalhe: { sqlstate: code } };
  }
  return { motivo: "db_indisponivel", detalhe: { codigo: code || null } };
}

// ---------------------------------------------------------------- contexto e ritmo
export class Ritmo {
  proximo = 0;
  intervalo: number;
  now: () => number;
  dormir: (ms: number) => Promise<void>;
  constructor(intervalo: number, now: () => number, dormir: (ms: number) => Promise<void>) {
    this.intervalo = intervalo;
    this.now = now;
    this.dormir = dormir;
  }
  // reserva a vez da proxima chamada ao provedor (o JS e de uma linha so: a reserva e atomica); false = passaria do prazo
  async vez(prazo: number): Promise<boolean> {
    const agora = this.now();
    const t = Math.max(agora, this.proximo);
    if (t > prazo) return false;
    this.proximo = t + this.intervalo;
    if (t > agora) await this.dormir(t - agora);
    return true;
  }
}
export function ritmoDoAmbiente(get: (k: string) => string | undefined) {
  const n = (k: string, min: number, max: number, padrao: number) => {
    const v = Number(get(k));
    return Number.isInteger(v) && v >= min && v <= max ? v : padrao;
  };
  return { por_minuto: n("CRAWL4AI_POR_MINUTO", 1, 1000, RITMO_PADRAO.por_minuto),
           simultaneas: n("CRAWL4AI_SIMULTANEAS", 1, 10, RITMO_PADRAO.simultaneas) };
}

export type Ctx = {
  // deno-lint-ignore no-explicit-any
  sb: any;
  c4key: string;
  orkey: string;
  t0: number;
  prazo: number;
  now: () => number;
  ritmo: Ritmo;
  saldo: string | null;
  // M2: o DISJUNTOR - o motivo de configuracao que parou este poll (a 1a empresa que o viu); com ele, nada mais e pago
  parado: string | null;
  // 9.0: o leitor local (OB_CX_SITE_LOCAL=1) - as fontes e os motivos locais, sem purga nem kick no fim do poll
  local?: boolean;
};
const resta = (c: Ctx) => c.prazo - c.now();
// 5.0 (v11): o retorno que e so o prazo deste poll - `retentar/sem_tempo` sem nenhum custo (o banco nao conta a 1a seguida,
// 045c/045d)
export const semTempoSemCusto = (s: { resultado: Record<string, unknown>; custo: { creditos?: unknown; cost_usd?: unknown }[] }) =>
  s.resultado.desfecho === "retentar" && s.resultado.motivo === "sem_tempo"
  && s.custo.every((x) => !(Number(x.creditos ?? 0) > 0) && !(Number(x.cost_usd ?? 0) > 0));
// review M3 da 5.0: a marca de UM job (a faixa a cria ao pega-lo) - quando ele comecou e se a vez que lhe faltou faltaria
// tambem com o poll inteiro (c4Scrape)
export type Marca = { inicio: number; naoCabe: boolean };

async function rpc(c: Ctx, nome: string, args: Record<string, unknown>): Promise<{ data: Record<string, unknown> | null; falha: Falha | null }> {
  const { data, error } = await c.sb.rpc(nome, args);
  return error ? { data: null, falha: rpcFailure(error) } : { data: data ?? null, falha: null };
}

function falhar(action: string | null, f: Falha, extra: Record<string, unknown> = {}): Response {
  const regra = FALHAS[f.motivo] ?? FALHAS.db_erro;
  console.warn("ob-cx-site: falhou", JSON.stringify({ action, motivo: f.motivo, natureza: regra.natureza, detalhe: f.detalhe ?? null }));
  return j({ ok: false, action, motivo: f.motivo, natureza: regra.natureza, o_que_fazer: regra.o_que_fazer,
             detalhe: f.detalhe ?? null, ...extra }, regra.http);
}

// ---------------------------------------------------------------- uma empresa (etapa home)
type Custo = Record<string, unknown>;
type Saida = { resultado: Record<string, unknown>; custo: Custo[]; contagem: string; aprofundar: boolean; concorrente: boolean;
  extra?: Record<string, number> };

const fimEm = (f: Fim, url: string | null, custo: Custo[], contagem: string): Saida => ({
  resultado: f.desfecho === "concluido"
    ? { desfecho: "concluido", situacao: f.situacao, motivo: f.motivo, ...(url ? { url_lida: url } : {}) }
    : { desfecho: f.desfecho, motivo: f.motivo },
  custo, contagem, aprofundar: false, concorrente: false,
});
const CONTAGEM: Record<string, string> = {
  sem_site: "sem_site", so_vagas_de_terceiros: "sem_site", nao_e_o_site: "sem_site", bloqueado: "bloqueados",
  bloqueado_robots: "bloqueados", robots_inalcancavel: "bloqueados", so_login: "bloqueados", fora_do_ar: "fora_do_ar",
  sem_conteudo: "sem_conteudo",
};
const contar = (f: Fim) => f.desfecho === "concluido" ? (CONTAGEM[f.situacao] ?? "sem_conteudo") : f.desfecho;

function custoC4(fonte: string, r: C4Resp, ok: boolean, motivo: string | null): Custo {
  return { fonte, creditos: r.creditos, paginas: ok ? 1 : 0, ok, ...(motivo ? { motivo } : {}),
           ...(r.status ? { status_http: r.status } : {}), duracao_ms: Math.max(0, Math.round(r.ms)) };
}

// A 1a tentativa do robots.txt: direto, do nosso lado (gratis), com os redirecionamentos seguidos A MAO (o RFC manda
// seguir ate 5) e o host de cada salto validado (m6: nada de IP privado, localhost ou metadata).
async function buscarRobots(c: Ctx, origem: string): Promise<{ status: number; texto: string } | { erro: string }> {
  let u = new URL(origem + "/robots.txt");
  for (let i = 0; i <= MAX_REDIRECTS; i++) {
    const t = Math.min(ROBOTS_MS, resta(c));
    if (t < CHAMADA_MIN_MS) return { erro: "sem_tempo" };
    try {
      const r = await fetch(u.href, { method: "GET", redirect: "manual", headers: { "User-Agent": UA }, signal: AbortSignal.timeout(t) });
      const loc = r.headers.get("location");
      if (r.status >= 300 && r.status < 400 && loc) {
        try { await r.body?.cancel(); } catch { /* ok */ }
        let prox: URL;
        try { prox = new URL(loc, u); } catch { return { erro: "robots_location_invalido" }; }
        if (prox.protocol !== "http:" && prox.protocol !== "https:") return { erro: "robots_location_invalido" };
        prox.hostname = prox.hostname.toLowerCase().replace(/\.$/, "");
        if (!hostValido(prox.hostname)) return { erro: "robots_destino_interno" };
        u = prox;
        continue;
      }
      if (r.status >= 200 && r.status < 300) return { status: r.status, texto: await lerAte(r, ROBOTS_MAX_BYTES) };
      try { await r.body?.cancel(); } catch { /* ok */ }
      return { status: r.status, texto: "" };
    } catch (e) {
      // 9.0: o IP do site (ou de um salto do robots) e de rede interna - a rede do leitor local recusou
      return { erro: (e as { name?: string })?.name === "DestinoInterno" ? "destino_interno" : "robots_rede" };
    }
  }
  return { erro: "robots_redirecionamentos" };
}

async function robotsDe(c: Ctx, origem: string, custo: Custo[], depois = IA_MIN_MS + CHAMADA_MIN_MS, marca?: Marca): Promise<Robots> {
  // 1a tentativa: direto, do nosso lado (gratis)
  const d = await buscarRobots(c, origem);
  let falhaDireta: string;
  if ("status" in d) {
    if (d.status >= 200 && d.status < 300) {
      const p = parseRobots(d.texto);
      return { kind: "ok", regras: p.regras, crawlDelay: p.crawlDelay, via: "direto" };
    }
    // RFC 9309: 4xx = "indisponivel" -> pode ler tudo. O 403/401 de WAF inclusive (m5 do review: o RFC e a techspec
    // aprovada - decisao registrada no README, nao mudada)
    if (d.status >= 400 && d.status < 500) return { kind: "ok", regras: [], crawlDelay: null, via: "4xx" };
    falhaDireta = `robots_${d.status}`;
  } else {
    // o robots.txt redireciona para um endereco interno: nao se segue, nem se pede ao provedor
    if (d.erro === "robots_destino_interno") return { kind: "inalcancavel", motivo: d.erro };
    // 9.0: o proprio site resolve para rede interna (a rede do leitor local recusou): nao se le - fora do ar
    if (d.erro === "destino_interno") return { kind: "falha", f: { desfecho: "concluido", situacao: "fora_do_ar", motivo: "destino_interno" } };
    falhaDireta = d.erro;
  }
  // 5xx, redirecionamento sem destino ou rede: 2a tentativa pelo provedor (outra rede); falhou de novo -> nao le (RFC:
  // inalcancavel = proibido). Ela deixa o tempo da leitura e da IA (`depois`: a da home, ou a do resumo no deep).
  const p = await c4Scrape(c, origem + "/robots.txt", ROBOTS_C4_MS, depois, false, marca);
  if (p.kind === "parado") return { kind: "falha", f: parada(c) };
  if (p.kind === "ok") {
    const txt = robotsDoMarkdown(str(p.body.markdown));
    const r = parseRobots(txt);
    // m4: o texto do provedor falha FECHADO; o numero de regras lidas vai no motivo do custo (auditavel depois)
    if (robotsIlegivel(txt, r)) {
      custo.push(custoC4("crawl4ai_robots", p, true, "robots_ilegivel"));
      return { kind: "inalcancavel", motivo: "robots_ilegivel" };
    }
    custo.push(custoC4("crawl4ai_robots", p, true, `regras_${Math.min(r.regras.length, 9999)}${p.desconhecido ? "_custo_estimado" : ""}`));
    return { kind: "ok", regras: r.regras, crawlDelay: r.crawlDelay, via: "provedor" };
  }
  if (p.kind === "sem_tempo") return { kind: "falha", f: { desfecho: "retentar", motivo: "sem_tempo" } };
  if (p.kind !== "http") {
    custo.push(custoC4("crawl4ai_robots", p, false, `crawl4ai_${p.kind}`));
    return { kind: "falha", f: { desfecho: "retentar", motivo: `crawl4ai_${p.kind}` } };
  }
  const k = classificarC4(p.status, p.body);
  custo.push(custoC4("crawl4ai_robots", p, false, "origem" in k ? `origin_error_${k.origem}` : k.motivo));
  if ("origem" in k) {
    // o site respondeu ao provedor: 4xx = pode ler; 5xx = inalcancavel
    if (k.origem >= 400 && k.origem < 500) return { kind: "ok", regras: [], crawlDelay: null, via: "4xx" };
    return { kind: "inalcancavel", motivo: falhaDireta };
  }
  if (k.desfecho === "concluido") return { kind: "inalcancavel", motivo: falhaDireta };
  return { kind: "falha", f: parar(c, k) };
}

// M2: o DISJUNTOR - o Fim de configuracao para o poll NA HORA: as outras faixas devolvem a empresa delas sem pagar mais
// nenhuma chamada (o c4Scrape e a IA conferem c.parado antes de pedir).
function parar(c: Ctx, f: Fim): Fim {
  if (f.desfecho === "configuracao") c.parado = c.parado ?? f.motivo;
  return f;
}
const parada = (c: Ctx): Fim => ({ desfecho: "configuracao", motivo: c.parado ?? "configuracao" });

// m11: redirecionado vai junto com o endereco gravado (url_lida), so na home concluida
const comRedir = (s: Saida, redir: boolean): Saida => {
  if (s.resultado.desfecho === "concluido" && s.resultado.url_lida) s.resultado.redirecionado = redir;
  return s;
};

// m12: a 2a chamada leva o PORQUE da 1a ter falhado (a temperatura 0 repetiria a mesma resposta) - so nomes de campo,
// nunca texto de pagina.
export const NOTA_ILEGIVEL = "\n\nATENÇÃO: a resposta anterior veio cortada ou fora do esquema. Responda só o JSON do esquema, com trechos curtos.";
export const notaSemLastro = (campos: string[]) =>
  "\n\nATENÇÃO: na resposta anterior, estes campos foram descartados - o trecho não estava na página palavra por palavra, " +
  "era curto demais para um campo de juízo, ou o motivo do bom_alvo não batia com os outros campos: " +
  (campos.length ? campos.join(", ") : "bom_alvo") +
  ". Copie cada trecho da PÁGINA, palavra por palavra, e escolha o motivo da lista que bate com os campos.";

export async function processarHome(c: Ctx, item: Record<string, unknown>, cfg: Cfg, ofertas: string, marca?: Marca): Promise<Saida> {
  const s = await processarHome0(c, item, cfg, ofertas, marca);
  if (s.resultado.desfecho === "configuracao") c.parado = c.parado ?? String(s.resultado.motivo);
  return s;
}

async function processarHome0(c: Ctx, item: Record<string, unknown>, cfg: Cfg, ofertas: string, marca?: Marca): Promise<Saida> {
  const custo: Custo[] = [];
  if (c.parado) return fimEm(parada(c), null, custo, "configuracao");
  // 1. o endereco, com o robots.txt de cada origem conferido ANTES de qualquer GET nela (m3) - uma vez por origem
  const robots = new Map<string, Robots>();
  const conferir = async (u: URL): Promise<Fim | null> => {
    let rb = robots.get(u.origin);
    if (!rb) { rb = await robotsDe(c, u.origin, custo, undefined, marca); robots.set(u.origin, rb); }
    if (rb.kind === "falha") return parar(c, rb.f);
    if (rb.kind === "inalcancavel") return { desfecho: "concluido", situacao: "robots_inalcancavel", motivo: rb.motivo };
    if (!permitido(caminhoDe(u.href), rb.regras)) return { desfecho: "concluido", situacao: "bloqueado_robots", motivo: "robots_proibe" };
    return null;
  };
  const nomes = [str(item.company_slug), str(obj(item.cadastro)?.name)];
  const end = await resolverEndereco(c, item.url_cadastro, conferir, nomes);
  if (end.tipo === "sem") {
    const f: Fim = { desfecho: "concluido", situacao: end.situacao, motivo: end.motivo };
    return fimEm(f, end.url, custo, contar(f));
  }
  if (end.tipo === "parada") {
    return comRedir(fimEm(end.f, end.f.desfecho === "concluido" ? end.url : null, custo, contar(end.f)), end.redirecionado);
  }
  const url = end.url;
  const redir = end.redirecionado;
  // 2. o endereco FINAL (sem query) tambem passa pelo robots - da origem ja lida, sem custo novo (RF-12)
  const pf = await conferir(new URL(url));
  if (pf) return comRedir(fimEm(pf, pf.desfecho === "concluido" ? url : null, custo, contar(pf)), redir);
  const rb = robots.get(new URL(url).origin);
  const regras = rb?.kind === "ok" ? rb.regras : [];
  // 3. a home (deixando o tempo INTEIRO da IA)
  let alvo = url;
  let p = await c4Scrape(c, alvo, SCRAPE_MS, IA_MIN_MS, false, marca);
  for (let volta = 0; ; volta++) {
    if (p.kind === "ok") { custo.push(custoC4("crawl4ai_scrape", p, true, p.desconhecido ? "custo_estimado" : null)); break; }
    if (p.kind === "parado") return fimEm(parada(c), null, custo, "configuracao");
    if (p.kind === "sem_tempo") return fimEm({ desfecho: "retentar", motivo: "sem_tempo" }, null, custo, "retentar");
    if (p.kind !== "http") {
      custo.push(custoC4("crawl4ai_scrape", p, false, `crawl4ai_${p.kind}`));
      const f: Fim = { desfecho: "retentar", motivo: `crawl4ai_${p.kind}` };
      return fimEm(f, null, custo, contar(f));
    }
    const k = classificarC4(p.status, p.body);
    if (!("origem" in k)) {
      custo.push(custoC4("crawl4ai_scrape", p, false, k.motivo));
      return comRedir(fimEm(parar(c, k), alvo, custo, contar(k)), redir);
    }
    custo.push(custoC4("crawl4ai_scrape", p, false, `origin_error_${k.origem}`));
    const raiz = new URL(alvo).origin + "/";
    // a pagina do cadastro sumiu (404/410) mas a raiz pode existir: uma volta pela raiz, tambem pelo robots
    if ((k.origem === 404 || k.origem === 410) && alvo !== raiz && volta === 0 && permitido("/", regras)) {
      alvo = raiz;
      p = await c4Scrape(c, alvo, SCRAPE_MS, IA_MIN_MS, false, marca);
      continue;
    }
    const f: Fim = [401, 403, 429, 451].includes(k.origem)
      ? { desfecho: "concluido", situacao: "bloqueado", motivo: `origin_error_${k.origem}` }
      : { desfecho: "concluido", situacao: "fora_do_ar", motivo: `origin_error_${k.origem}` };
    return comRedir(fimEm(f, alvo, custo, contar(f)), redir);
  }
  const pagina = limparMarkdown(str(p.body.markdown)).slice(0, PAGINA_MAX);
  if (normalizar(pagina).length < PAGINA_MIN) {
    const f: Fim = { desfecho: "concluido", situacao: "sem_conteudo", motivo: "pagina_curta" };
    return comRedir(fimEm(f, alvo, custo, contar(f)), redir);
  }
  // 4. a decisao (uma 2a chamada so para resposta ilegivel, sem lastro ou recusa do provedor que nao e configuracao -
  //    e com a nota do que deu errado)
  const conteudo = preencher(cfg.prompt, { ofertas, cadastro: textoCadastro(item.cadastro), url: alvo, pagina });
  let nota = "";
  for (let tentativa = 1; tentativa <= 2; tentativa++) {
    if (c.parado) return fimEm(parada(c), null, custo, "configuracao");
    if (resta(c) < IA_MIN_MS) {
      if (tentativa === 1) return fimEm({ desfecho: "retentar", motivo: "sem_tempo" }, null, custo, "retentar");
      break;
    }
    const r = await chamarIA(c, corpoIA(cfg, conteudo + nota), IA_MS, IA_CUSTO_ESTIMADO_USD);
    if (r.kind === "erro") {
      custo.push({ fonte: "openrouter_site_home", cost_usd: r.custo, modelo: cfg.model, ok: false, motivo: r.motivo,
                   ...(r.status ? { status_http: r.status } : {}), duracao_ms: Math.max(0, Math.round(r.ms)), ...r.tokens });
      const mo = prefixoIA(r.motivo);
      if (IA_CONFIG.has(r.motivo)) return fimEm(parar(c, { desfecho: "configuracao", motivo: mo }), null, custo, "configuracao");
      if (IA_TRANSITORIO.has(r.motivo)) return fimEm({ desfecho: "retentar", motivo: mo }, null, custo, "retentar");
      if (r.motivo === "moderacao") break;
      continue;
    }
    const dados = r.cortada ? null : lerResposta(r.conteudo);
    const m = dados ? montarDecisao(dados, pagina, alvo) : null;
    const motivoIA = r.cortada ? "saida_cortada" : !m || m.tipo === "invalida" ? "json_invalido"
      : m.tipo === "sem_lastro" ? "sem_lastro" : null;
    custo.push({ fonte: "openrouter_site_home", cost_usd: r.custo, modelo: r.modelo, ok: motivoIA === null,
                 ...(motivoIA ? { motivo: motivoIA } : r.estimado ? { motivo: "custo_estimado" } : {}),
                 status_http: r.status, duracao_ms: Math.max(0, Math.round(r.ms)), ...r.tokens });
    if (!m || m.tipo === "invalida") { nota = NOTA_ILEGIVEL; continue; }
    if (m.tipo === "sem_lastro") { nota = notaSemLastro(m.descartados); continue; }
    if (m.tipo === "situacao") {
      const f: Fim = { desfecho: "concluido", situacao: m.situacao, motivo: m.motivo };
      return comRedir(fimEm(f, alvo, custo, contar(f)), redir);
    }
    // a decisao montada passa no espelho do validador do banco (por construcao; se nao passar, e bug: sem decisao)
    if (decisaoErro(m.decisao) !== null || trechosNaoAchados(m.decisao, normalizar(pagina)).length) break;
    return {
      resultado: { desfecho: "concluido", situacao: "lido", url_lida: alvo, decisao: m.decisao, modelo: r.modelo,
                   aprofundar: m.aprofundar, redirecionado: redir },
      custo, contagem: "lidos", aprofundar: m.aprofundar, concorrente: m.concorrente,
    };
  }
  // RF-11: o modelo falhou - a pagina foi lida, a decisao nao existe; a pessoa segue com o LinkedIn (validade 7 dias)
  return { resultado: { desfecho: "concluido", situacao: "lido", url_lida: alvo, motivo: "decisao_indisponivel", redirecionado: redir },
           custo, contagem: "sem_decisao", aprofundar: false, concorrente: false };
}

// ---------------------------------------------------------------- o aprofundamento (etapa deep, 4.0)
type Pag = { url: string; nivel: number; md: string };
type Txt = { url: string; nivel: number; texto: string };

// Os links internos que o crawl4ai devolve com parse.links ({internal: [{href, text}]}; aceita lista de textos)
export function linksDe(r: Record<string, unknown>): string[] {
  const l = obj(r.links) ?? obj(obj(r.parse)?.links);
  const a = Array.isArray(l?.internal) ? l!.internal as unknown[] : Array.isArray(r.links) ? r.links as unknown[] : [];
  return a.map((x) => (typeof x === "string" ? x : str(obj(x)?.href))).filter(Boolean);
}

// Os candidatos de um nivel: o MESMO site da home (m5 do review da 4.0: www. x raiz e http x https sao o mesmo site, lido
// pela origem da home - o robots ja lido), sem query nem ancora, permitidos pelo robots, nunca equipe/login/aviso/blog/
// arquivo, na ordem da PRIORIDADE e do caminho mais curto; no maximo n.
const semWww = (h: string) => h.replace(/^www\./, "");
export function escolher(links: string[], origem: string, regras: RegraRobots[], vistos: Set<string>, n: number): string[] {
  const c: { u: string; p: number; k: number; i: number }[] = [], host = semWww(new URL(origem).hostname);
  links.forEach((h, i) => {
    let u: URL;
    try { u = new URL(h, origem + "/"); } catch { return; }
    if (/^https?:$/.test(u.protocol) && semWww(u.hostname) === host) u = new URL(u.pathname + u.search, origem);
    u.search = ""; u.hash = "";
    const k = u.pathname.replace(/\/+$/, "") || "/";
    let p = u.pathname.toLowerCase();
    try { p = decodeURIComponent(p); } catch { /* fica codificado */ }
    if (u.origin !== origem || u.href.length > 500 || vistos.has(k) || EQUIPE.test(p) || EXCLUIR.test(p)
        || !permitido(u.pathname, regras)) return;
    vistos.add(k);
    const q = PRIORIDADE.findIndex((r) => r.test(p));
    c.push({ u: u.href, p: q < 0 ? PRIORIDADE.length : q, k: k.split("/").length, i });
  });
  return c.sort((a, b) => a.p - b.p || a.k - b.k || a.i - b.i).slice(0, Math.max(0, n)).map((x) => x.u);
}

type Lote = { kind: "ok" | "http" | "rede" | "silencio" | "sem_tempo" | "parado"; status?: number; body?: Record<string, unknown>;
  paginas: { url: string; md: string; r: Record<string, unknown> }[]; erros: string[]; creditos: number; desconhecido: boolean;
  cortado: boolean; ms: number };
const num = (v: unknown) => {
  const x = typeof v === "number" || (typeof v === "string" && v.trim() !== "") ? Number(v) : NaN;
  return Number.isFinite(x) && x >= 0 ? x : null;
};
// O codigo do provedor numa linha do lote que falhou (nunca texto de pagina): origin_error_404, blocked, no_credit...
export const motivoLinha = (o: Record<string, unknown>) =>
  /(no_credit|plan_cap|spend_cap|login[-_ ]?wall|blocked|no[-_ ]?answer|origin[-_ ]?error:?\s*\d{3}|busy)/
    .exec(`${str(o.error)} ${str(o.reason)} ${str(obj(o.result)?.reason)}`.toLowerCase())?.[1].replace(/[-: ]+/g, "_")
    ?? "pagina_falhou";

// O fim da leitura de um lote: LOTE_MS, e nunca depois de prazo - DEEP_FIM_MS - FOLGA_MS (o resumo e o upload inteiros
// pela frente, com a folga do corte)
export const fimLeitura = (t0: number, prazo: number) => Math.min(t0 + LOTE_MS, prazo - DEEP_FIM_MS - FOLGA_MS);
// /scrape/batch: NDJSON, uma linha por pagina quando fica pronta (custo na linha) e a ultima com o custo do lote (o lote
// nao tem x-c4-cost). Lido ate fimLeitura e cortado ali: o que chegou fica.
async function c4Lote(c: Ctx, urls: string[], comLinks: boolean): Promise<Lote> {
  const out: Lote = { kind: "ok", paginas: [], erros: [], creditos: 0, desconhecido: false, cortado: false, ms: 0 };
  if (c.parado) return { ...out, kind: "parado" };
  if (!(await c.ritmo.vez(fimLeitura(Infinity, c.prazo) - CHAMADA_MIN_MS))) return { ...out, kind: "sem_tempo" };
  if (c.parado) return { ...out, kind: "parado" };
  const t0 = c.now(), ate = fimLeitura(t0, c.prazo);
  if (ate - t0 < CHAMADA_MIN_MS) return { ...out, kind: "sem_tempo" };
  const pedidas = new Set(urls), ac = new AbortController();
  let soma = 0, total: number | null = null;
  try {
    const r = await fetch(C4 + "/scrape/batch", {
      method: "POST", headers: { Authorization: `Bearer ${c.c4key}`, "Content-Type": "application/json" },
      body: JSON.stringify({ urls, format: "md", ...(comLinks ? { parse: { links: true } } : {}) }),
      signal: AbortSignal.any([ac.signal, AbortSignal.timeout(ate - t0)]),
    });
    const saldo = r.headers.get("x-c4-balance");
    if (saldo !== null) c.saldo = saldo;
    if (!r.ok || !r.body) {
      let b: Record<string, unknown> = {};
      try { b = obj(JSON.parse(await r.text())) ?? {}; } catch { /* corpo nao e JSON */ }
      return { ...out, kind: "http", status: r.ok ? 502 : r.status, body: b, ms: c.now() - t0 };
    }
    const rd = r.body.getReader(), dec = new TextDecoder();
    let buf = "";
    for (let fim = false; !fim;) {
      const { value, done } = await rd.read();
      fim = done;
      buf += value ? dec.decode(value, { stream: true }) : "";
      const linhas = buf.split("\n");
      buf = fim ? "" : linhas.pop()!;
      for (const l of linhas) {
        let o: Record<string, unknown> | null = null;
        try { o = obj(JSON.parse(l)); } catch { o = null; }
        if (!o) continue;
        if (obj(o.summary)) { total = num(obj(o.summary)!.cost); continue; }
        const res = obj(o.result) ?? {};
        const ok = o.ok === true && typeof res.markdown === "string" && pedidas.has(str(o.url));
        const cu = num(o.cost);
        if (cu === null && ok) out.desconhecido = true;
        soma += cu ?? (ok ? CREDITOS_DESCONHECIDOS : 0);
        if (ok) out.paginas.push({ url: str(o.url), md: res.markdown as string, r: res });
        else out.erros.push(motivoLinha(o));
      }
      if (!fim && c.now() >= ate) { out.cortado = true; ac.abort(); try { await rd.cancel(); } catch { /* ok */ } break; }
    }
  } catch (e) {
    const nome = (e as { name?: string })?.name ?? "";
    if (!out.paginas.length && !out.erros.length) {
      return { ...out, kind: nome === "TimeoutError" || nome === "AbortError" ? "silencio" : "rede", ms: c.now() - t0 };
    }
    out.cortado = true;
  }
  out.creditos = total ?? soma;
  out.desconhecido = out.desconhecido && total === null;
  out.ms = c.now() - t0;
  return out;
}
const custoLote = (l: Lote, motivo?: string): Custo => ({
  fonte: "crawl4ai_batch", creditos: l.creditos, paginas: l.paginas.length, ok: l.paginas.length > 0,
  ...(motivo ? { motivo } : l.cortado ? { motivo: "lote_cortado" } : l.desconhecido ? { motivo: "custo_estimado" }
    : l.erros.length ? { motivo: `paginas_falharam_${Math.min(l.erros.length, 99)}` } : {}),
  ...(l.status ? { status_http: l.status } : {}), duracao_ms: Math.max(0, Math.round(l.ms)) });

// O esquema do resumo (strict: todo objeto fechado e com todos os campos); oferta_id so dos ids ATIVOS
const EV_SCHEMA = { type: "object", additionalProperties: false, required: ["trecho", "url"],
  properties: { trecho: { type: "string" }, url: { type: "string" } } };
export const resumoSchema = (ids: string[]) => ({
  type: "object", additionalProperties: false, required: ["ofertas", "ganchos"],
  properties: {
    ofertas: { type: "array", items: { type: "object", additionalProperties: false, required: ["oferta_id", "aderencia", "motivo", "evidencias"],
      properties: { oferta_id: { type: "string", enum: ids }, aderencia: { type: "string", enum: [...ADERENCIAS, "nao_da_para_saber"] },
        motivo: { type: "string" }, evidencias: { type: "array", items: EV_SCHEMA } } } },
    ganchos: { type: "array", items: { type: "object", additionalProperties: false, required: ["fato", "trecho", "url"],
      properties: { fato: { type: "string" }, trecho: { type: "string" }, url: { type: "string" } } } },
  },
});
// O pedido do resumo. LGPD: data_collection DENY e require_parameters (como a ob-cx-ai); SEM temperature (o Sonnet 5.5
// nao a aceita em provedor nenhum - com require_parameters seria 404).
export function corpoDeep(cfg: Cfg, conteudo: string, ids: string[]) {
  return { model: cfg.model, max_tokens: MAX_TOKENS_DEEP, reasoning: RACIOCINIO_DEEP, messages: [{ role: "user", content: conteudo }],
    response_format: { type: "json_schema", json_schema: { name: "resumo_empresa", strict: true, schema: resumoSchema(ids) } },
    provider: { data_collection: "deny", require_parameters: true }, usage: { include: true } };
}

// Da resposta do modelo para o resumo gravavel (ob_cx_site_resumo_erro, 044b). A conferencia em TODOS os niveis: cada
// trecho (8-300) e procurado na pagina da URL citada (a URL tem de ser de uma pagina LIDA); a evidencia fora cai, a
// oferta sem evidencia (ou sem motivo) vira "nao da para saber" (null), o gancho sem URL ou sem trecho achado cai.
// Nada conferido (nenhuma oferta com lastro e nenhum gancho) = sem lastro.
const semBarra = (u: string) => u.trim().replace(/\/+$/, "");
// RF-20: o numero que o fato (ou o motivo) afirma tem de estar no trecho conferido (4.4: "Mais de 21 milhoes" com um trecho
// sem o 21) - M3 do review da 4.0: COM a grandeza (21 milhoes != 21 bilhoes; 2,6 mi = 2,6 milhoes; 21.000 != 21 mil)
const grandeza = (x = "") => x === "%" ? "%" : /^(milh|milli|mi$|mm|m$)/.test(x) ? "M" : /^b/.test(x) ? "B" : /^tri/.test(x) ? "T" : x ? "k" : "";
const numeros = (s: string) => [...normalizar(s).matchAll(/(\d+(?:[.,]\d+)*)\s*(milh|milli|mil\b|k\b|thousand|mi\b|mm\b|m\b|bilh|billi|bi\b|bn\b|b\b|tri|%)?/g)]
  .map((m) => m[1].replace(/\D/g, "") + grandeza(m[2]));
export const numerosNoTrecho = (texto: string, trechos: string[]) => numeros(texto).every((n) => trechos.some((t) => numeros(t).includes(n)));
// M3: a palavra com maiuscula no MEIO de uma frase do fato (lugar, marca: "sede em Curitiba", "no Chile") tem de estar no
// trecho ou no nome da empresa. O resto do fato ("lider nacional") nao se confere: o lastro da copy e o TRECHO (06_task.md).
const maiusculas = (s: string) => [...s.matchAll(/(?<=[^\s.!?:;]\s+["'(\u{201C}]?)\p{Lu}[\p{L}\p{N}&-]*/gu)].map((m) => normalizar(m[0]));
export const fatoConferido = (fato: string, trecho: string, nome = "") => numerosNoTrecho(fato, [trecho]) &&
  maiusculas(fato).every((w) => new RegExp(`(^|[^\\p{L}\\p{N}])${esc(w)}($|[^\\p{L}\\p{N}])`, "u").test(normalizar(trecho + " | " + nome)));
// m2 do review da 4.0: nome de pessoa nunca vira gancho nem evidencia - um cargo junto de um Nome Sobrenome derruba a citacao
// (o "quem somos" e lido; o nome de quem esta nele nao sai daqui)
const CARGO = /(^|[^\p{L}])(ceo|cto|cfo|coo|cio|cmo|presidente|fundador[a]?|fundad[ao]|co-?founder|founder|s[oó]ci[oa]s?|diretor[a]?|director|gerente|head|chairman|vp|dra?\.|sra?\.)(?!\p{L})/iu;
export const temPessoa = (s: string) => CARGO.test(s) && /\p{Lu}\p{Ll}+\s+(?:(?:d[aeo]s?|e)\s+)?\p{Lu}\p{Ll}+/u.test(s);
export type Resumida = { tipo: "invalida" } | { tipo: "sem_lastro" } | { tipo: "resumo"; resumo: Record<string, unknown>; ganchos: number };
export function montarResumo(dados: unknown, pags: Txt[], ofertas: Record<string, unknown>[], nome = ""): Resumida {
  const d = obj(dados);
  if (!d || !Array.isArray(d.ofertas) || !Array.isArray(d.ganchos)) return { tipo: "invalida" };
  const pg = new Map(pags.map((p) => [semBarra(p.url), { url: p.url, n: normalizar(p.texto) }]));
  let fora = 0, perdidos = 0, tiradas = 0;
  const ev = (x: unknown) => {
    const o = obj(x), p = pg.get(semBarra(str(o?.url))), t = trechoLimpo(o?.trecho);
    if (!o || !p || cps(t) < 8 || cps(t) > 300 || !achado(t, p.n) || temPessoa(t)) { fora++; return null; }
    return { trecho: t, url: p.url };
  };
  const unicos = <T extends { trecho: string }>(l: (T | null)[]) =>
    l.filter((x, i): x is T => !!x && l.findIndex((y) => y?.trecho === x.trecho) === i);
  const brutas = (d.ofertas as unknown[]).map(obj);
  const ofs = ofertas.map((of) => {
    const m = brutas.find((x) => x?.oferta_id === of.id);
    const a = str(m?.aderencia), mot = [...trechoLimpo(m?.motivo)].slice(0, 240).join("");
    const evs = ADERENCIAS.includes(a) && Array.isArray(m?.evidencias) ? unicos((m!.evidencias as unknown[]).map(ev)).slice(0, 3) : [];
    const ok = evs.length > 0 && mot.length > 0 && numerosNoTrecho(mot, evs.map((e) => e.trecho));
    // m1 do review da 4.0: a aderencia que o modelo deu e a conferencia tirou e contada (descartados.aderencias)
    if (ADERENCIAS.includes(a) && !ok) tiradas++;
    return { oferta_id: of.id, versao_oferta: of.version, aderencia: ok ? a : null, motivo: ok ? mot : null, evidencias: ok ? evs : [] };
  });
  const ganchos = unicos((d.ganchos as unknown[]).map((g) => {
    const fato = trechoLimpo(obj(g)?.fato), e = ev(g);
    if (!e || cps(fato) < 10 || cps(fato) > 200 || !fatoConferido(fato, e.trecho, nome) || temPessoa(fato)) { perdidos++; return null; }
    return { fato, ...e };
  })).slice(0, GANCHOS_MAX);
  if (!ofs.some((o) => o.aderencia) && !ganchos.length) return { tipo: "sem_lastro" };
  return { tipo: "resumo", ganchos: ganchos.length, resumo: { versao: 1, ofertas: ofs, ganchos,
    paginas: pags.map((p) => ({ url: p.url, nivel: p.nivel })), descartados: { evidencias: fora, ganchos: perdidos, aderencias: tiradas } } };
}
export const NOTA_SEM_LASTRO_DEEP = "\n\nATENÇÃO: na resposta anterior, nenhum trecho estava na página da URL citada, palavra por palavra. " +
  "Copie cada trecho da PÁGINA e use a URL exata do cabeçalho \"### URL:\" dela.";

// O Markdown de cada pagina em cx-sites/<company_slug>/<lido_em>/<n>.md (= ob_cx_site_prefixo; o "%" do slug vira "!"
// na chave - ob_cx_site_chave -, o Storage nao aceita "%"). Upsert: a mesma leitura substitui. Um upload falhou = apaga
// os desta leitura e devolve null (o resumo vai sem prefixo; a purga leva o que sobrar).
export const carimbo = (lido: string) => new Date(Date.parse(lido)).toISOString().replace(/[-:.]/g, "");
export const chaveStorage = (s: string) => s.replace(/%/g, "!");
async function guardar(c: Ctx, slug: string, lido: string, pags: Pag[]): Promise<string | null> {
  const pref = `${slug}/${carimbo(lido)}/`, k = chaveStorage(pref);
  if (!/^[a-z0-9._!-]+\/\d{8}T\d{9}Z\/$/i.test(k)) return null;
  const st = c.sb.storage.from(BUCKET);
  const nomes = pags.map((_, i) => `${k}${i + 1}.md`);
  const rs = await Promise.all(pags.map((p, i) => st.upload(nomes[i], p.md.slice(0, MD_MAX), { contentType: "text/markdown", upsert: true })
    .catch(() => ({ error: true }))));
  if (rs.every((r: { error?: unknown }) => !r?.error)) return pref;
  try { await st.remove(nomes); } catch { /* a purga leva */ }
  return null;
}

// A purga (m2 da 2.0): o banco lista o que nao e da leitura atual e valida, por pasta de empresa; a edge apaga.
async function purgar(c: Ctx): Promise<Record<string, unknown>> {
  const l = await rpc(c, "ob_cx_site_purga_lista", {});
  if (l.falha) return { erro: l.falha.motivo };
  const nomes = (Array.isArray(l.data) ? l.data as unknown[] : []).map(str).filter(Boolean);
  if (!nomes.length) return { apagados: 0, falhou: 0 };
  const { data, error } = await c.sb.storage.from(BUCKET).remove(nomes);
  return error ? { apagados: 0, falhou: nomes.length } : { apagados: Array.isArray(data) ? data.length : 0, falhou: 0 };
}

export async function processarDeep(c: Ctx, item: Record<string, unknown>, cfg: Cfg, ofertas: Record<string, unknown>[], textoOf: string, marca?: Marca): Promise<Saida> {
  const custo: Custo[] = [];
  const sai = (desfecho: string, motivo: string): Saida =>
    ({ resultado: { desfecho, motivo }, custo, contagem: desfecho, aprofundar: false, concorrente: false });
  if (c.parado) return sai("configuracao", c.parado);
  const site = obj(item.site), lido = str(site?.lido_em), u0 = normalizarUrl(site?.url_lida);
  if (!u0 || !Number.isFinite(Date.parse(lido))) return sai("falhou", "sem_leitura_da_home");
  if (resta(c) < DEEP_FIM_MS + DEEP_LEITURA_MIN_MS) return sai("retentar", "sem_tempo");
  // 1. o robots.txt da origem (o MESMO caminho da home: direto, 2a tentativa pelo provedor) e a home com os links - pagos
  // so se, depois da vez deles, ainda couberem duas vezes do ritmo (as duas faixas) antes do lote (4.4: a Sicoob pagou a
  // home e nao teve vez para o lote)
  const depoisHome = DEEP_FIM_MS + 2 * c.ritmo.intervalo + CHAMADA_MIN_MS;
  const rb = await robotsDe(c, u0.origin, custo, depoisHome, marca);
  // 9.0: o destino interno (concluido na home) fecha o deep como falhou
  if (rb.kind === "falha") return sai(rb.f.desfecho === "concluido" ? "falhou" : parar(c, rb.f).desfecho, rb.f.motivo);
  if (rb.kind === "inalcancavel") return sai("retentar", "robots_inalcancavel");
  if (!permitido(caminhoDe(u0.href), rb.regras)) return sai("falhou", "robots_proibe");
  // M1 do review da 4.0: o Crawl-delay decide ANTES de pagar a home - acima de CRAWL_DELAY_MAX_MS o deep nao cabe num poll
  // (falhou/crawl_delay_alto, sem custo); abaixo, a home so e paga se depois dela couber tambem o intervalo do site
  const atraso = Math.max(0, Number(rb.crawlDelay ?? 0)) * 1000;
  if (atraso > CRAWL_DELAY_MAX_MS) return sai("falhou", "crawl_delay_alto");
  const h = await c4Scrape(c, u0.href, SCRAPE_MS, depoisHome + atraso, true, marca);
  if (h.kind !== "ok") {
    if (h.kind === "parado") return sai("configuracao", parada(c).motivo);
    if (h.kind === "sem_tempo") return sai("retentar", "sem_tempo");
    if (h.kind !== "http") { custo.push(custoC4("crawl4ai_scrape", h, false, `crawl4ai_${h.kind}`)); return sai("retentar", `crawl4ai_${h.kind}`); }
    const k = classificarC4(h.status, h.body), mo = "origem" in k ? `origin_error_${k.origem}` : k.motivo;
    custo.push(custoC4("crawl4ai_scrape", h, false, mo));
    return "origem" in k || k.desfecho === "concluido" ? sai("falhou", mo) : sai(parar(c, k).desfecho, mo);
  }
  custo.push(custoC4("crawl4ai_scrape", h, true, h.desconhecido ? "custo_estimado" : null));
  const pags: Pag[] = [{ url: u0.href, nivel: 1, md: str(h.body.markdown) }];
  // 2. os niveis: o lote de cada um com os links (menos o ultimo); com Crawl-delay, uma pagina por pedido e o intervalo do
  // site ANTES de cada uma (a home foi a 1a) - nunca um sono que passe do fim da leitura (M1)
  const vistos = new Set([u0.pathname.replace(/\/+$/, "") || "/"]);
  let links = linksDe(h.body);
  nivel: for (let nivel = 2; nivel <= NIVEIS_MAX && pags.length < PAGINAS_MAX; nivel++) {
    const urls = escolher(links, u0.origin, rb.regras, vistos, PAGINAS_MAX - pags.length);
    if (!urls.length) break;
    links = [];
    for (const g of atraso ? urls.map((u) => [u]) : [urls]) {
      if (atraso) {
        if (c.now() + atraso + CHAMADA_MIN_MS > fimLeitura(Infinity, c.prazo)) {
          if (pags.length === 1) return sai("retentar", "sem_tempo");
          break nivel;
        }
        await c.ritmo.dormir(atraso);
      }
      const l = await c4Lote(c, g, nivel < NIVEIS_MAX);
      if (l.kind === "parado") return sai("configuracao", parada(c).motivo);
      if (l.kind === "http") {
        const k = classificarC4(l.status!, l.body!), mo = "origem" in k ? `origin_error_${k.origem}` : k.motivo;
        custo.push(custoLote(l, mo));
        if (!("origem" in k) && k.desfecho === "configuracao") return sai(parar(c, k).desfecho, mo);
        if (pags.length === 1) return sai("retentar", mo);
        break nivel;
      }
      if (l.kind !== "ok") {
        if (l.kind !== "sem_tempo") custo.push(custoLote(l, `crawl4ai_${l.kind}`));
        if (pags.length === 1) return sai("retentar", l.kind === "sem_tempo" ? "sem_tempo" : `crawl4ai_${l.kind}`);
        break nivel;
      }
      custo.push(custoLote(l));
      const sem = l.erros.find((e) => /^(no_credit|plan_cap|spend_cap)$/.test(e));
      if (sem) return sai(parar(c, { desfecho: "configuracao", motivo: sem }).desfecho, sem);
      for (const p of l.paginas) if (pags.length < PAGINAS_MAX) { pags.push({ url: p.url, nivel, md: p.md }); links.push(...linksDe(p.r)); }
      if (l.cortado) break nivel;
    }
  }
  // 3. o resumo (o texto de cada pagina cortado para caber em TEXTO_DEEP_MAX)
  const lim = Math.min(PAGINA_DEEP_MAX, Math.floor(TEXTO_DEEP_MAX / pags.length));
  const txts: Txt[] = pags.map((p) => ({ url: p.url, nivel: p.nivel, texto: limparMarkdown(p.md).slice(0, lim) }));
  if (normalizar(txts.map((p) => p.texto).join(" ")).length < PAGINA_MIN) return sai("falhou", "sem_conteudo");
  const conteudo = preencher(cfg.prompt, { ofertas: textoOf, cadastro: textoCadastro(item.cadastro), url: u0.href,
    paginas: txts.map((p) => `### URL: ${p.url}\n${p.texto}`).join("\n\n") });
  const ids = ofertas.map((o) => str(o.id));
  let nota = "";
  for (let tentativa = 1; tentativa <= 2; tentativa++) {
    if (c.parado) return sai("configuracao", c.parado);
    // sem o tempo inteiro do resumo pela frente: volta para a fila (com o custo pago, conta tentativa)
    if (resta(c) < DEEP_FIM_MS) return sai("retentar", "sem_tempo");
    const r = await chamarIA(c, corpoDeep(cfg, conteudo + nota, ids), IA_DEEP_MS, IA_DEEP_CUSTO_ESTIMADO_USD);
    if (r.kind === "erro") {
      custo.push({ fonte: "openrouter_site_deep", cost_usd: r.custo, modelo: cfg.model, ok: false, motivo: r.motivo,
                   ...(r.status ? { status_http: r.status } : {}), duracao_ms: Math.max(0, Math.round(r.ms)), ...r.tokens });
      const mo = prefixoIA(r.motivo);
      if (IA_CONFIG.has(r.motivo)) return sai(parar(c, { desfecho: "configuracao", motivo: mo }).desfecho, mo);
      if (IA_TRANSITORIO.has(r.motivo)) return sai("retentar", mo);
      if (r.motivo === "moderacao") return sai("falhou", mo);
      nota = NOTA_ILEGIVEL;
      continue;
    }
    const dados = r.cortada ? null : lerResposta(r.conteudo);
    const m = dados ? montarResumo(dados, txts, ofertas, str(obj(item.cadastro)?.name)) : null;
    const motivoIA = r.cortada ? "saida_cortada" : !m || m.tipo === "invalida" ? "json_invalido" : m.tipo === "sem_lastro" ? "sem_lastro" : null;
    custo.push({ fonte: "openrouter_site_deep", cost_usd: r.custo, modelo: r.modelo, ok: motivoIA === null,
                 ...(motivoIA ? { motivo: motivoIA } : r.estimado ? { motivo: "custo_estimado" } : {}),
                 status_http: r.status, duracao_ms: Math.max(0, Math.round(r.ms)), ...r.tokens });
    if (!m || m.tipo !== "resumo") { nota = m?.tipo === "sem_lastro" ? NOTA_SEM_LASTRO_DEEP : NOTA_ILEGIVEL; continue; }
    // 4. o Markdown, SO depois do resumo valer (nenhum objeto sem o registro)
    const pref = await guardar(c, str(item.company_slug), lido, pags);
    return { resultado: { desfecho: "concluido", resumo: m.resumo, modelo: r.modelo, lido_em: lido, ...(pref ? { storage_prefix: pref } : {}) },
             custo, contagem: "aprofundados", aprofundar: false, concorrente: false,
             extra: { paginas: pags.length, ganchos: m.ganchos, markdown_falhou: pref ? 0 : 1 } };
  }
  return sai("falhou", "resumo_indisponivel");
}

// ---------------------------------------------------------------- acoes
type Placar = Record<string, number>;

// 9.0: o MODO LOCAL num ponto so - as fontes de custo do leitor (local_* sem creditos; claude_code_site_* com US$ 0 - a
// assinatura, inclusive a chamada abortada que a nuvem cobrava pelo teto - e o equivalente em API) e os motivos
// (crawl4ai_* do provedor viram leitor_*, do servidor local; openrouter_* da IA viram claude_*, do adaptador). O que o
// codigo decide (desfecho, situacao, tentativa) nao muda: so o nome de quem respondeu e o dinheiro, que e zero.
export const localizarMotivo = (m: unknown): unknown =>
  typeof m === "string" ? m.replace(/^crawl4ai_/, "leitor_").replace(/^openrouter_(?!site_)/, "claude_") : m;
export function localizar(s: Saida): Saida {
  s.custo = s.custo.map((x) => {
    const f = str(x.fonte);
    const m = x.motivo === undefined ? {} : { motivo: localizarMotivo(x.motivo) };
    if (f.startsWith("crawl4ai_")) {
      const { creditos: _c, ...resto } = x;
      return { ...resto, fonte: "local_" + f.slice("crawl4ai_".length), ...m };
    }
    if (f.startsWith("openrouter_site_")) return { ...x, fonte: "claude_code_site_" + f.slice("openrouter_site_".length), cost_usd: 0, ...m };
    return x;
  });
  if (s.resultado.motivo !== undefined) s.resultado.motivo = localizarMotivo(s.resultado.motivo);
  return s;
}

async function aplicar(c: Ctx, it: Record<string, unknown>, s: Saida): Promise<string | null> {
  const args = { p_job_id: it.job_id, p_claim_id: it.claim_id, p_resultado: s.resultado, p_custo: s.custo, p_actor: ACTOR, p_dry_run: false };
  let a = await rpc(c, "ob_cx_site_apply", args);
  if (a.falha?.motivo === "db_indisponivel") a = await rpc(c, "ob_cx_site_apply", args);
  if (a.falha && (s.resultado.decisao || s.resultado.resumo) && a.falha.detalhe?.codigo === "resultado_invalido") {
    // o banco recusou a decisao ou o resumo (edge e banco fora de contrato): grava a leitura sem a decisao, ou fecha o
    // deep - o custo nunca se perde (o Markdown que subiu, sem registro, sai na purga)
    a = await rpc(c, "ob_cx_site_apply", { ...args, p_resultado: s.resultado.resumo
      ? { desfecho: "falhou", motivo: "resumo_recusado_pelo_banco" }
      : { desfecho: "concluido", situacao: "lido", url_lida: s.resultado.url_lida, motivo: "decisao_recusada_pelo_banco",
          ...(typeof s.resultado.redirecionado === "boolean" ? { redirecionado: s.resultado.redirecionado } : {}) } });
  }
  return a.falha ? a.falha.motivo : null;
}

// Um prompt do banco (texto + prompt_configs ativo com modelo) com os marcadores; senao, a Response de prompt_ausente
async function lerPrompt(c: Ctx, id: string, marcadores: string[]): Promise<Cfg | Response> {
  const pr = await c.sb.from("prompts").select("prompt").eq("id", id).maybeSingle();
  if (pr.error) return falhar("poll", rpcFailure(pr.error));
  const pc = await c.sb.from("prompt_configs").select("llm_model, temperature, active").eq("prompt_id", id).maybeSingle();
  if (pc.error) return falhar("poll", rpcFailure(pc.error));
  const texto = str(pr.data?.prompt);
  if (!texto || !str(pc.data?.llm_model) || pc.data?.active !== true || marcadores.some((m) => !texto.includes(m))) {
    return falhar("poll", { motivo: "prompt_ausente", detalhe: { prompt_id: id } });
  }
  const temp = pc.data?.temperature;
  return { model: str(pc.data.llm_model), temperature: temp === null || temp === undefined ? null : Number(temp), prompt: texto };
}

async function acaoPoll(c: Ctx, roundId: string | null, limite: number, simultaneas: number, soPurga = false): Promise<Response> {
  // os prompts e as ofertas ANTES de pegar qualquer job: configuracao faltando nao tranca empresa nenhuma. M2 do review da
  // 4.0: SO para purgar, nada disso - o lease sem job (p_rounds vazio), a purga e o release, sem kick (o relogio e o cron)
  let cfg = null as unknown as Cfg, cfgDeep = cfg, linhasOf: Record<string, unknown>[] = [], ofertas = "", ofertasDeep = "";
  if (!soPurga) {
    const a = await lerPrompt(c, PROMPT_ID, MARCADORES);
    if (a instanceof Response) return a;
    const b = await lerPrompt(c, PROMPT_DEEP_ID, MARCADORES_DEEP);
    if (b instanceof Response) return b;
    const of = await c.sb.from("ob_offers_luby")
      .select("id, name, resolve, setores, porte_minimo, mercados, contraindicacoes, sinais_v2, version")
      .eq("active", true).not("setores", "is", null).order("id");
    if (of.error) return falhar("poll", rpcFailure(of.error));
    if (!Array.isArray(of.data) || of.data.length === 0) return falhar("poll", { motivo: "sem_oferta_ativa" });
    [cfg, cfgDeep, linhasOf] = [a, b, of.data as Record<string, unknown>[]];
    [ofertas, ofertasDeep] = [textoOfertas(linhasOf), textoOfertas(linhasOf, true)];
  }

  const worker = crypto.randomUUID();
  const placar: Placar = { processados: 0, lidos: 0, sem_decisao: 0, sem_site: 0, bloqueados: 0, fora_do_ar: 0, sem_conteudo: 0,
    concorrentes: 0, aprofundar: 0, aprofundados: 0, paginas: 0, ganchos: 0, markdown_falhou: 0, retentar: 0, configuracao: 0,
    falhou: 0, apply_falhou: 0 };
  let creditos = 0, usd = 0;
  let pegos = 0;
  // 5.0 (achado da integracao, v11): o job que volta `retentar/sem_tempo` SEM custo chegou tarde demais para este poll - a
  // faixa PARA (o banco o devolve sem recuo e sem contar devolucao, 045c: pega-lo de novo agora seria um laco).
  // Review M3 da 5.0 (v12): o que NAO caberia nem com o poll inteiro (a marca do job, c4Scrape) vai `sem_tempo_no_inicio`
  // - o banco conta e recua (045d), entao a faixa segue. A guarda `sem_progresso` da v11 saiu: o 1o job de cada faixa ou
  // cabe, ou e `sem_tempo_no_inicio` (conta), ou so ficou sem vez porque outra faixa a reservou (e essa pagou) - um poll
  // sem nenhum progresso deixou de existir (e o banco conta a 2a devolucao tardia seguida do mesmo job, 045d).
  let parouPor: string | null = null;
  let ocupado = false;
  let tomou = false;

  const faixa = async () => {
    try {
      for (;;) {
        if (parouPor || c.parado || c.now() - c.t0 > INICIO_MS || pegos >= limite) return;
        pegos++;
        const cl = await rpc(c, "ob_cx_site_claim", { p_worker_id: worker, p_limit: 1, p_lease_s: LEASE_S,
          p_rounds: soPurga ? [] : roundId ? [roundId] : null, p_actor: ACTOR, p_dry_run: false });
        if (cl.falha) { parouPor = parouPor ?? `claim_${cl.falha.motivo}`; return; }
        if (cl.data?.worker_ocupado) { ocupado = true; return; }
        tomou = true;
        const it = obj((cl.data?.itens as unknown[] | undefined)?.[0]);
        if (!it) return;
        const marca: Marca = { inicio: c.now(), naoCabe: false };
        const s = it.etapa === "deep" ? await processarDeep(c, it, cfgDeep, linhasOf, ofertasDeep, marca) : await processarHome(c, it, cfg, ofertas, marca);
        if (c.local) localizar(s);
        const semTempo = semTempoSemCusto(s);
        if (semTempo && marca.naoCabe) s.resultado.motivo = "sem_tempo_no_inicio";
        if (s.resultado.desfecho === "configuracao") c.parado = c.parado ?? String(s.resultado.motivo);
        for (const x of s.custo) { creditos += Number(x.creditos ?? 0); usd += Number(x.cost_usd ?? 0); }
        const e = await aplicar(c, it, s);
        placar.processados++;
        if (e) { placar.apply_falhou++; continue; }
        placar[s.contagem] = (placar[s.contagem] ?? 0) + 1;
        for (const [k, v] of Object.entries(s.extra ?? {})) placar[k] += v;
        if (s.aprofundar) placar.aprofundar++;
        if (s.concorrente) placar.concorrentes++;
        if (s.resultado.desfecho === "configuracao") parouPor = parouPor ?? String(s.resultado.motivo);
        if (semTempo && !marca.naoCabe) return;
      }
    } catch (e) {
      // m7: uma excecao inesperada para so esta faixa - o poll responde e o worker e solto no finally. Vai para o log
      // so o NOME do erro (a mensagem pode citar texto de pagina: o JSON.parse do V8 cita).
      const nome = String((e as { name?: string })?.name ?? "Error").replace(/[^A-Za-z0-9_]/g, "").slice(0, 40) || "Error";
      console.warn("ob-cx-site: erro_inesperado", JSON.stringify({ nome }));
      parouPor = parouPor ?? "erro_inesperado";
    }
  };

  let reinvocar = false;
  let kick: string | null = null;
  let purga: Record<string, unknown> | string | null = null;
  try {
    await Promise.all(Array.from({ length: soPurga ? 1 : simultaneas }, () => faixa()));
  } finally {
    // o fim, SEMPRE (m7): a purga (com o lease do worker: nenhum upload anda; so com tempo), soltar o lease e SO DEPOIS
    // o kick (o encadeamento). Sem o lease, nada a purgar nem a soltar.
    if (tomou) {
      if (c.local) purga = "no_leitor";
      else try { purga = c.now() <= c.prazo - 2 * DB_TIMEOUT_MS ? await purgar(c) : "sem_tempo"; } catch { purga = "erro"; }
      const rl = await rpc(c, "ob_cx_site_worker_release", { p_worker_id: worker, p_actor: ACTOR, p_dry_run: false });
      if (rl.falha) kick = `release_${rl.falha.motivo}`;
      else if (c.local) kick = "laco_do_leitor";
      else if (!soPurga) {
        const k = await rpc(c, "ob_cx_site_kick", {});
        if (k.falha) kick = `kick_${k.falha.motivo}`;
        else { reinvocar = k.data?.chamado === true; kick = reinvocar ? "chamado" : str(k.data?.motivo) || null; }
      }
    }
  }
  parouPor = parouPor ?? c.parado;
  if (c.local && parouPor) parouPor = String(localizarMotivo(parouPor));
  const resposta = { ok: !parouPor, action: "poll", round_id: roundId, worker_ocupado: ocupado && !tomou, ...placar,
    reinvocar, kick, purga, parou_por: parouPor, o_que_fazer: oQueFazer(parouPor),
    custo: { creditos: Math.round(creditos * 1000) / 1000, usd: Math.round(usd * 1e6) / 1e6 },
    creditos_saldo: c.saldo, ms: c.now() - c.t0 };
  console.log("ob-cx-site: poll", JSON.stringify(resposta));
  return j(resposta, 200);
}

async function acaoCancel(c: Ctx, roundId: string, dryRun: boolean): Promise<Response> {
  const r = await rpc(c, "ob_cx_site_cancel", { p_round_id: roundId, p_actor: ACTOR, p_dry_run: dryRun });
  if (r.falha) return falhar("cancel", r.falha, { dry_run: dryRun });
  const d = r.data ?? {};
  return j({ ok: true, action: "cancel", round_id: roundId, dry_run: dryRun, cancelados: d.cancelados ?? 0,
             pendentes: d.pendentes ?? 0, em_voo: d.em_voo ?? 0, presumido_usd: d.presumido_usd ?? 0,
             rodada_ativa: d.rodada_ativa ?? null });
}

// ---------------------------------------------------------------- entrada
export async function handler(req: Request, now: () => number = Date.now,
                              dormir: (ms: number) => Promise<void> = (ms) => new Promise((r) => setTimeout(r, ms))): Promise<Response> {
  if (req.method !== "POST") return falhar(null, { motivo: "metodo_invalido" });
  const t0 = now();
  // 9.0: o leitor local - o segredo e o header PROPRIOS da edge fina (nunca o LI_PUSH_SECRET, que abre as edges do LinkedIn)
  const local = Deno.env.get("OB_CX_SITE_LOCAL") === "1";
  const nomeSegredo = local ? "CX_SITE_LOCAL_SECRET" : "LI_PUSH_SECRET";
  // Falha fechada: nada de corpo, banco nem provedor antes do header.
  const secret = Deno.env.get(nomeSegredo);
  if (!secret) return falhar(null, { motivo: "secret_ausente", detalhe: { segredo: nomeSegredo } });
  if (req.headers.get(local ? "x-cx-site-local" : "x-li-secret") !== secret) return falhar(null, { motivo: "nao_autorizado" });

  const body = obj(await req.json().catch(() => null));
  if (!body) return falhar(null, { motivo: "corpo_invalido" });
  const action = str(body.action);
  if (!["poll", "cancel"].includes(action)) return falhar(null, { motivo: "acao_invalida", detalhe: { acoes: ["poll", "cancel"] } });
  const roundId = body.round_id === undefined || body.round_id === null ? null : String(body.round_id);
  if (roundId !== null && !UUID_RE.test(roundId)) return falhar(action, { motivo: "round_id_invalido" });
  if (roundId === null && action === "cancel") return falhar(action, { motivo: "round_id_invalido" });
  // 9.0: no leitor local o poll e de UMA analise (o lease e da rodada)
  if (local && roundId === null) return falhar(action, { motivo: "round_id_invalido" });
  if (body.dry_run !== undefined && typeof body.dry_run !== "boolean") return falhar(action, { motivo: "dry_run_invalido" });
  const limite = body.limite === undefined || body.limite === null ? LIMITE_PADRAO : body.limite;
  if (!(Number.isInteger(limite) && (limite as number) >= 1 && (limite as number) <= 50)) return falhar(action, { motivo: "limite_invalido" });

  const sbUrl = Deno.env.get("SUPABASE_URL");
  const sbKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const c4key = Deno.env.get("CRAWL4AI_API_KEY");
  const orkey = Deno.env.get("OPENROUTER_API_KEY");
  // 9.0: no leitor local nao ha service role nem chave de provedor - o cliente da edge fina leva o segredo dela
  const exigidos: [string, string | undefined][] = local ? [["SUPABASE_URL", sbUrl]] : [["SUPABASE_URL", sbUrl], ["SUPABASE_SERVICE_ROLE_KEY", sbKey]];
  if (action === "poll" && !local) exigidos.push(["CRAWL4AI_API_KEY", c4key], ["OPENROUTER_API_KEY", orkey]);
  for (const [nome, v] of exigidos) if (!v) return falhar(action, { motivo: "secret_ausente", detalhe: { segredo: nome } });

  const sb = createClient(sbUrl!, local ? secret : sbKey!, {
    global: {
      fetch: (input: RequestInfo | URL, init?: RequestInit) => {
        const lim = AbortSignal.timeout(DB_TIMEOUT_MS);
        return fetch(input, { ...init, signal: init?.signal ? AbortSignal.any([init.signal, lim]) : lim });
      },
    },
  });
  const ritmo = ritmoDoAmbiente((k) => Deno.env.get(k));
  const c: Ctx = { sb, c4key: local ? "" : c4key ?? "", orkey: local ? "" : orkey ?? "", t0, prazo: t0 + PRAZO_MS, now,
                   ritmo: new Ritmo(Math.ceil(60_000 / ritmo.por_minuto), now, dormir), saldo: null, parado: null, local };
  if (action === "cancel") return acaoCancel(c, roundId!, body.dry_run !== false);
  return acaoPoll(c, roundId, limite as number, ritmo.simultaneas, body.purga === true);
}

Deno.serve((req) => handler(req));
