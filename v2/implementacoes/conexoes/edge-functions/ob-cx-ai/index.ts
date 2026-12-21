// ob-cx-ai — a IA da campanha de conexoes (prd-campanha-conexoes): `score` (tarefa 5.0), `voice` e `copy` (tarefa 6.0,
// descritas no bloco "voz e copy" mais abaixo).
//
// Contrato: POST + header x-li-secret, corpo {action:"score"|"voice"|"copy", round_id, dry_run?, ...}
//   score {round_id, dry_run?, limite?} -> {ok, action, round_id, dry_run, fase, processados, pontuados, reprovados,
//                                           sem_saida_util, liberados, esgotados, restantes, em_voo, reinvocar,
//                                           custo:{chamadas, usd, projetado_usd?}, motivos, corte, ms}
//   - dry_run TRUE por padrao (CX-23): sem `dry_run:false` so diz quantos faltam e quanto deve custar.
//   - `limite` (1-1000, padrao 200) = quantas pessoas ESTA chamada pontua; `reinvocar:true` = chame de novo.
//   - quando ninguem mais falta, a propria chamada fecha a pontuacao: aplica o cut_score (decisao 21) e anda
//     a rodada para `pontuada` (ob_cx_score_finish); o resultado vem em `corte`.
// verify_jwt=false e FALHA FECHADA no header, antes de qualquer leitura de banco ou chamada externa.
//
// O QUE ELA FAZ: adaptador. A fila, a reserva por lote, as tentativas, o custo no teto e o corte sao das RPCs
// da 018 (ob_cx_score_*). Aqui: ler o prompt versionado (prompts/prompt_configs), chamar o OpenRouter, e a
// BARREIRA (RF-12) antes de qualquer nota chegar ao usuario, em duas camadas (v5, review M1):
//   1) DETERMINISTICA: nota inteira de 0 a 100; justificativa nao vazia, ate 300 caracteres, UMA frase, sem emoji;
//      evidencias com lastro NO CAMPO que dizem; nenhum termo proprio (palavra com maiuscula - a 1a tambem, se nao for
//      palavra comum de inicio -, sigla, numero) fora do enriquecimento DA PESSOA (o vocabulario da OFERTA nao conta:
//      so o nome dela, "Luby", "LinkedIn" e meses); nenhuma empresa de OUTRO perfil da rodada.
//   2) O JUIZ: uma 2a chamada (prompt ob_cx_score_juiz_v1) recebe a pessoa e a justificativa e LISTA as afirmacoes
//      sem lastro - a licao da calibracao: a lista vem de quem nao escreveu o texto. Lista nao vazia reprova.
// Reprovado VOLTA A FILA (tentativa paga). Nunca texto inventado, nunca conserto silencioso. Na 3a tentativa
// paga sem nota, a pessoa sai como sem_dado/'nota_sem_lastro' (decidido na RPC).
//
// SEM TETO PROPRIO PARA A IA (decisao da dona, 5.1 / CX-49): o custo de cada chamada entra em spent_usd e em
// ob_cx_cost_daily, mas nao barra. Os freios sao: 3 tentativas pagas por pessoa; timeout e 200 sem choices PAGOS e
// CONTADOS (o OpenRouter cobra o pedido nao-streaming abortado); erro passageiro sem custo recua a reserva da
// pessoa por 5 min e, na 5a vez, ela sai (ia_indisponivel - 023); erro de configuracao para tudo.
//
// ERROS, sempre nomeados e com a NATUREZA separada (licao do poller IMAP):
//   configuracao: secret_ausente · prompt_ausente · chave_recusada · sem_credito · modelo_indisponivel ·
//                 politica_de_dados · parametros_nao_suportados (404/400/503 decididos pela MENSAGEM do provedor) ·
//                 pedido_recusado · saida_cortada (metade do lote ou mais) · db_erro · recusa_do_banco
//   transitorio:  http_429 · http_5xx · openrouter_sem_resposta · falha_de_rede · db_indisponivel
//   provedor:     resposta_inesperada · sem_saida_util_em_lote (3+ pessoas, todas sem saida util)
//   dado:         fase_invalida · pontuacao_incompleta
//   por pessoa (gravados, nao derrubam a chamada): sem_saida_util (json_invalido, resposta_vazia, campos_faltando,
//                 formato_inesperado, sem_resposta_paga, resposta_longa_demais, juiz_indisponivel) e as reprovacoes
//                 da barreira e do juiz (juiz_sem_lastro, v9: codigo_na_frase, fato_datado, juiz_trecho_sem_lastro), mais
//                 moderacao (403 de moderacao e do TEXTO da pessoa).
// `secret_lookup_failed` nao existe AQUI (segredos de Edge Function Secrets); quem le o Vault e o chamador.
//
// LGPD: o perfil vai ao OpenRouter com provider.data_collection = "deny" (FIXO). Nada de texto de perfil nem
// de justificativa em log ou na resposta - so contadores, motivos e custo. Nome da pessoa nunca vai ao modelo.
//
// v8 (tarefa 6.0 de prd-site-empresa-e-ofertas - a nota e a mensagem usando o site; banco 048/049/050):
//   * O PONTEIRO: o prompt de cada uso (score, score_juiz, voz, copy, copy_juiz) vem de ob_cx_prompts_vigentes(), lido uma vez
//     por chamada ANTES de reservar; trocar de prompt = inserir a versao nova e trocar o ponteiro por migration. Sem o uso =
//     prompt_ausente (nunca um id padrao em silencio).
//   * A PESSOA traz empresa.site (049). O LASTRO do site e o TRECHO (e a URL) - nunca o "fato" do gancho nem um trecho com
//     nome de pessoa (paraLastro): e o que entra no corpus das duas barreiras, no campo de evidencia "site" (novo em CAMPOS),
//     no que a NOTA ve e no que os dois JUIZES veem. O redator do copy recebe o fato como sugestao.
//   * M2 do review da 1.0: da OFERTA, so name + resolve sao lastro da copy (ofertaLastro) - no corpus da barreira e no que o
//     juiz do copy ve. Setores, porte, cargos, sinais e contraindicacoes sao regua.
// v9 (review da 6.0; banco 051/052/052b): a URL sai do lastro (so o trecho). A COPY ve paraCopy (redator, barreira e juiz:
//   sem o fato, sem URL, sem aderencia/bom alvo/porte; sobre a empresa, os trechos de setor/vende/publico e dos ganchos - m5;
//   na 3a tentativa, sem ganchos). O juiz do copy lista {afirmacao, trecho} e a edge confere o trecho (juiz_trecho_sem_lastro);
//   fato_datado; codigo_na_frase (m6) na justificativa e na copy; o id do ponteiro com o prefixo do uso (m2b); o prompt usado
//   vai em cada resultado e o apply o grava no evento do lote (m2a).

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// v19 (21/12/2026) — tarefa 13.0 de prd-alertas-acionaveis, etapa B2 (13.4): chamar() passa a REGISTRAR cada chamada ao
// OpenRouter em ob_ia_chamadas (bloco "IA registro" abaixo), e a falta da OPENROUTER_API_KEY tambem. A classificacao
// propria (classifyOpenRouter, FALHAS) e todas as decisoes ficam como estavam: o registro usa a regra do bloco comum sobre
// o mesmo corpo (ver o mapeamento na ficha 13_task.md, "Etapa B2"). ref_id = item_id da pessoa; acao = o prompt (cfg.id).
// Rollback: ob-cx-ai.v18.rollback.ts (o publicado ate 21/12).
type RegCx = { sb: any; ref: unknown };


export const ACTOR = "ob-cx-ai";
// O JUIZ (review M1): uma 2a chamada, separada, que recebe a pessoa e a justificativa e LISTA as afirmacoes sem lastro.
// A lista vem de quem nao escreveu o texto (a licao da calibracao: o redator listando o que usou e o oposto).
export const MAX_TOKENS_JUIZ = 1000;
// v8: os USOS que o ponteiro (ob_cx_prompts_vigentes) resolve em prompt_id
export const USOS = ["score", "score_juiz", "voz", "copy", "copy_juiz"] as const;
// Parar o lote inteiro por "todo mundo sem saida util" so faz sentido com gente bastante no lote (review m3).
export const LOTE_MIN_PARADA = 3;
export const OPENROUTER = "https://openrouter.ai/api/v1/chat/completions";
// Pessoas por lote (uma chamada ao modelo por pessoa, todas do lote em paralelo).
export const LOTE = 10;
export const LIMITE_PADRAO = 200;
// A parede da edge e ~150 s. O orcamento e checado ANTES de cada lote; o pior caso depois da ultima checagem que
// passou e: claim 15 + modelo 25 + juiz 20 + apply 15 + (apply de novo 15 + custo fora do lote 15 | finish 15) = 105 s
// -> 40 + 105 = 145 < 150.
export const TIME_BUDGET_MS = 40_000;
export const LLM_TIMEOUT_MS = 25_000;
export const JUIZ_TIMEOUT_MS = 20_000;
export const DB_TIMEOUT_MS = 15_000;
// O limite de SAIDA inclui o raciocinio do modelo: com 400, o Haiku 5.5 gastou os 400 pensando e devolveu conteudo
// vazio nas 15 chamadas da integracao de 15/10. 2000 tokens de saida custam no maximo ~US$ 0,001 por chamada.
export const MAX_TOKENS = 2000;
export const MAX_JUSTIFICATIVA = 300;
// Custo sem usage.cost: estimado PARA CIMA, no preco de um modelo caro (US$/token). Nunca zero.
export const PRECO_TETO = { entrada: 15e-6, saida: 75e-6 };

export const CAMPOS = ["cargo", "empresa", "industria", "porte", "localidade", "experiencia", "formacao", "competencia", "headline", "site"] as const;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type Natureza = "configuracao" | "transitorio" | "provedor" | "dado" | "pedido";
type Regra = { natureza: Natureza; http: number; o_que_fazer: string };

export const FALHAS: Record<string, Regra> = {
  nao_autorizado:          { natureza: "pedido", http: 401, o_que_fazer: "Mandar o header x-li-secret com o LI_PUSH_SECRET do Vault." },
  corpo_invalido:          { natureza: "pedido", http: 400, o_que_fazer: "Mandar JSON {action, round_id}." },
  acao_invalida:           { natureza: "pedido", http: 400, o_que_fazer: "As acoes sao score, voice e copy." },
  round_id_invalido:       { natureza: "pedido", http: 400, o_que_fazer: "round_id tem de ser o uuid da rodada." },
  dry_run_invalido:        { natureza: "pedido", http: 400, o_que_fazer: "dry_run e true (simular, o padrao) ou false (gravar)." },
  limite_invalido:         { natureza: "pedido", http: 400, o_que_fazer: "limite e um inteiro de 1 a 1000 (quantas pessoas esta chamada pontua)." },
  secret_ausente:          { natureza: "configuracao", http: 500, o_que_fazer: "Cadastrar o segredo nomeado em detalhe nos Edge Function Secrets do projeto; vale sem redeploy." },
  prompt_ausente:          { natureza: "configuracao", http: 500, o_que_fazer: "O prompt do uso (detalhe: uso/prompt_id) nao esta no banco: o ponteiro ob_cx_prompts_vigentes() (048/050) tem de apontar para um prompt com prompt_configs ativo, llm_model e os marcadores." },
  rodada_inexistente:      { natureza: "pedido", http: 404, o_que_fazer: "Conferir o round_id (ob_cx_round_status)." },
  fase_invalida:           { natureza: "dado", http: 409, o_que_fazer: "A acao nao cabe na fase da rodada: a pontuacao roda com a rodada triada (ob_cx_screen antes); o cartao de voz e congelado com a revisao 1 aplicada; o copy comeca com a voz congelada, mandando toques e limite_caracteres." },
  pontuacao_incompleta:    { natureza: "dado", http: 409, o_que_fazer: "Ainda ha gente sem nota: chamar a pontuacao de novo." },
  chave_recusada:          { natureza: "configuracao", http: 502, o_que_fazer: "O OpenRouter recusou a OPENROUTER_API_KEY dos Edge Function Secrets: conferir a chave." },
  sem_credito:             { natureza: "configuracao", http: 502, o_que_fazer: "A conta do OpenRouter esta sem credito: recarregar no OpenRouter." },
  modelo_indisponivel:     { natureza: "configuracao", http: 502, o_que_fazer: "O OpenRouter nao serve o modelo de prompt_configs.llm_model (o prompt da acao): trocar o modelo (decisao da dona)." },
  politica_de_dados:       { natureza: "configuracao", http: 502, o_que_fazer: "Nenhum provedor do modelo aceita data_collection=deny (o perfil e dado de terceiro): trocar o modelo, ou ajustar a politica de privacidade da conta no OpenRouter (decisao da dona)." },
  parametros_nao_suportados: { natureza: "configuracao", http: 502, o_que_fazer: "Nenhum provedor do modelo aceita a saida estruturada pedida: trocar o modelo (decisao da dona)." },
  pedido_recusado:         { natureza: "configuracao", http: 502, o_que_fazer: "O OpenRouter recusou o pedido (400): o modelo pode nao aceitar saida estruturada; ver detalhe." },
  http_429:                { natureza: "transitorio", http: 503, o_que_fazer: "Limite de requisicoes do OpenRouter: chamar de novo em alguns minutos." },
  http_5xx:                { natureza: "transitorio", http: 503, o_que_fazer: "O OpenRouter ou o provedor do modelo esta com erro: chamar de novo mais tarde." },
  openrouter_sem_resposta: { natureza: "transitorio", http: 503, o_que_fazer: "O OpenRouter ficou em silencio: chamar de novo." },
  falha_de_rede:           { natureza: "transitorio", http: 503, o_que_fazer: "Nao chegou no OpenRouter: chamar de novo." },
  resposta_inesperada:     { natureza: "provedor", http: 502, o_que_fazer: "O OpenRouter respondeu 200 sem `choices`: chamar de novo; se repetir, ver o log da edge." },
  saida_cortada:           { natureza: "configuracao", http: 502, o_que_fazer: "O modelo gastou o limite de tokens de saida (MAX_TOKENS) antes de responder - em geral raciocinando. A tentativa NAO conta para a pessoa; subir MAX_TOKENS ou baixar o esforco de raciocinio e chamar de novo." },
  sem_saida_util_em_lote:  { natureza: "provedor", http: 502, o_que_fazer: "O lote INTEIRO voltou sem saida aproveitavel (motivo em detalhe): parou para nao gastar as tentativas de todo mundo no mesmo erro. Ver o motivo antes de chamar de novo." },
  db_indisponivel:         { natureza: "transitorio", http: 503, o_que_fazer: "O banco nao respondeu: chamar de novo em alguns minutos." },
  db_erro:                 { natureza: "configuracao", http: 500, o_que_fazer: "O banco recusou com erro de SQL ou do PostgREST: ver o codigo em detalhe e o log da edge." },
  recusa_do_banco:         { natureza: "configuracao", http: 500, o_que_fazer: "Uma RPC da feature recusou a chamada da edge (codigo em detalhe): edge e banco fora de contrato." },
  // ---- tarefa 6.0: voz e copy
  exemplos_invalidos:      { natureza: "pedido", http: 400, o_que_fazer: "exemplos e uma lista de ate 10 textos (cada um de 1 a 2.000 caracteres, ate 12.000 no total) escritos pelo dono." },
  refazer_invalido:        { natureza: "pedido", http: 400, o_que_fazer: "refazer e true (construir um cartao novo, pago) ou false (reusar o que existe, o padrao)." },
  toques_invalidos:        { natureza: "pedido", http: 400, o_que_fazer: "toques e um inteiro de 1 a 3 (quantas mensagens por pessoa), mandado junto com limite_caracteres." },
  limite_de_caracteres_invalido: { natureza: "pedido", http: 400, o_que_fazer: "limite_caracteres e um inteiro de 100 a 1000 (o teto de cada mensagem), mandado junto com toques." },
  copy_ja_comecou:         { natureza: "dado", http: 409, o_que_fazer: "A rodada ja tem texto escrito com outros toques/teto: chamar o copy sem toques e limite_caracteres (vale o que ja esta fixado)." },
  copy_em_voo:             { natureza: "transitorio", http: 409, o_que_fazer: "Ha um lote sendo escrito com os toques/teto atuais: esperar ele voltar (ate 5 min) e so entao trocar os parametros." },
  copy_congelado:          { natureza: "dado", http: 409, o_que_fazer: "Toques e teto do copy nao mudam depois de escrito o primeiro texto." },
  voz_nao_aprovada:        { natureza: "dado", http: 409, o_que_fazer: "A conta nao tem cartao de voz aprovado: construir (acao voice), mostrar ao dono e aprovar com o sim dele (ob_cx_voice_approve)." },
  ninguem_aprovado:        { natureza: "dado", http: 409, o_que_fazer: "A revisao 1 nao deixou ninguem aprovado: nao ha para quem escrever." },
  conta_sem_provider_id:   { natureza: "configuracao", http: 500, o_que_fazer: "li_senders.provider_id da conta esta vazio: sem ele os posts da propria conta nao sao lidos. Preencher pelo cadastro da conta." },
  leitura_sem_cota:        { natureza: "transitorio", http: 503, o_que_fazer: "O balde de leitura da conta (read_tokens) esta vazio agora: chamar de novo em alguns minutos." },
  conta_inativa:           { natureza: "configuracao", http: 409, o_que_fazer: "A conta esta desativada no motor (li_senders.active=false)." },
  conta_inexistente:       { natureza: "configuracao", http: 404, o_que_fazer: "A conta da rodada nao esta em li_senders." },
  unipile_chave_recusada:  { natureza: "configuracao", http: 502, o_que_fazer: "A Unipile recusou a UNIPILE_API_KEY (401): conferir o segredo nos Edge Function Secrets." },
  conta_recusada_pela_unipile: { natureza: "configuracao", http: 502, o_que_fazer: "A Unipile recusou ler pela conta (403/422 - detalhe traz o tipo): em geral, conta desconectada; reconectar no painel (nunca recriar)." },
  perfil_proprio_nao_encontrado: { natureza: "configuracao", http: 502, o_que_fazer: "A Unipile nao achou o perfil da propria conta pelo provider_id (404): conferir li_senders.provider_id." },
  unipile_http_429:        { natureza: "transitorio", http: 503, o_que_fazer: "Limite de requisicoes da Unipile: chamar de novo em alguns minutos." },
  unipile_http_5xx:        { natureza: "transitorio", http: 503, o_que_fazer: "A Unipile esta com erro: chamar de novo mais tarde." },
  unipile_sem_resposta:    { natureza: "transitorio", http: 503, o_que_fazer: "A Unipile ficou em silencio: chamar de novo." },
  falha_de_rede_unipile:   { natureza: "transitorio", http: 503, o_que_fazer: "Nao chegou na Unipile: chamar de novo." },
  resposta_inesperada_unipile: { natureza: "provedor", http: 502, o_que_fazer: "A Unipile respondeu sem a lista de posts (items): chamar de novo; se repetir, ver o log da edge." },
  sem_material_de_voz:     { natureza: "dado", http: 422, o_que_fazer: "A conta nao tem post proprio e nenhum exemplo foi colado: pedir ao dono 2 ou 3 mensagens que ele mesmo escreveu (a voz nunca e inventada)." },
  cartao_reprovado:        { natureza: "provedor", http: 502, o_que_fazer: "O modelo devolveu um cartao fora da regra (motivo em detalhe): nada foi gravado; chamar de novo (nova chamada paga)." },
  cartao_invalido:         { natureza: "configuracao", http: 500, o_que_fazer: "O banco recusou o cartao (ob_cx_voice_save): edge e banco fora de contrato." },
};
const PARA_TUDO = new Set(["chave_recusada", "sem_credito", "modelo_indisponivel", "politica_de_dados", "parametros_nao_suportados", "pedido_recusado", "saida_cortada"]);

export type Falha = { motivo: string; detalhe?: Record<string, unknown> };

function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}

// ---------------------------------------------------------------- texto
// Escapes com chaves (\u{...}): a forma de 4 digitos vira o proprio caractere no deploy (memoria do projeto).
const semAcento = (s: string) => s.normalize("NFD").replace(/[\u{0300}-\u{036f}]/gu, "");
export function norm(s: unknown): string {
  return typeof s === "string" ? semAcento(s).toLowerCase().replace(/[^a-z0-9]+/g, " ").trim() : "";
}
// `agulha` aparece em `palheiro` como sequencia de PALAVRAS inteiras (os dois ja normalizados).
export const contem = (palheiro: string, agulha: string) => agulha !== "" && ` ${palheiro} `.includes(` ${agulha} `);

export function textos(v: unknown): string[] {
  if (typeof v === "string") return v.trim() ? [v] : [];
  if (Array.isArray(v)) return v.flatMap(textos);
  if (v && typeof v === "object") return Object.values(v as Record<string, unknown>).flatMap(textos);
  if (typeof v === "number") return [String(v)];
  return [];
}

// deno-lint-ignore no-explicit-any
type Pessoa = Record<string, any>;

// O LASTRO DA PESSOA (v8; M3 e m2 do review da 4.0 de prd-site-empresa-e-ofertas). Do site, so o que PROVA: o trecho copiado
// da pagina e a URL de "setor", "vende", "publico", das evidencias da "oferta" e dos "ganchos", mais os codigos (valor,
// aderencia, bom_alvo). NUNCA o "fato" do gancho (parafrase do modelo do deep, conferida so no numero e na maiuscula), nunca
// trecho com nome de pessoa (cargo + Nome Sobrenome - a mesma regra da ob-cx-site), nunca chave que nao esteja nesta lista
// (motivo, o que vier de novo). E o que entra no corpus das barreiras, no campo "site" e no que a nota e os juizes veem.
// v9 (M2 do review da 6.0): a URL tambem sai - o caminho dela ("/2021-digital-display-line") virava lastro nas duas barreiras.
// Ela fica no objeto do banco (049/051) so como referencia.
const CARGO_PESSOA = /(^|[^\p{L}])(ceo|cto|cfo|coo|cio|cmo|presidente|fundador[a]?|fundad[ao]|co-?founder|founder|s[oó]ci[oa]s?|diretor[a]?|director|gerente|head|chairman|vp|dra?\.|sra?\.)(?!\p{L})/iu;
export const temPessoa = (s: unknown) => typeof s === "string" && CARGO_PESSOA.test(s) && /\p{Lu}\p{Ll}+\s+(?:(?:d[aeo]s?|e)\s+)?\p{Lu}\p{Ll}+/u.test(s);
const prova = (x: unknown) => (x && typeof x === "object" && !temPessoa((x as Pessoa).trecho) ? { trecho: (x as Pessoa).trecho } : null);
export function paraLastro(p: Pessoa): Pessoa {
  const emp: Pessoa | null = p?.empresa && typeof p.empresa === "object" ? p.empresa : null;
  const site: Pessoa | null = emp?.site && typeof emp.site === "object" ? emp.site : null;
  if (!site) return p;
  const l: Pessoa = {};
  for (const k of ["setor", "vende", "publico"]) {
    const pv = prova(site[k]);
    if (pv) l[k] = { valor: site[k].valor, ...pv };
  }
  if (typeof site.bom_alvo === "string") l.bom_alvo = site.bom_alvo;
  if (site.oferta && typeof site.oferta === "object") {
    l.oferta = { aderencia: site.oferta.aderencia, evidencias: (Array.isArray(site.oferta.evidencias) ? site.oferta.evidencias : []).map(prova).filter(Boolean) };
  }
  const g = (Array.isArray(site.ganchos) ? site.ganchos : []).map(prova).filter(Boolean);
  if (g.length) l.ganchos = g;
  return { ...p, empresa: { ...emp, site: l } };
}
// M2 do review da 1.0: da OFERTA, so o nome e o que ela resolve sao lastro. Setores, porte, cargos, sinais e contraindicacoes
// (no formato 2, com numeros e siglas: "12 meses", "desde 1995", ERP, SUSEP, 200) sao a regua de quem escolheu a pessoa.
export const ofertaLastro = (o: unknown) => ({ name: (o as Pessoa | null)?.name ?? null, resolve: (o as Pessoa | null)?.resolve ?? null });
// v9 (M2 e m5 do review da 6.0): o que a COPY ve - o redator, a barreira e o juiz. O lastro, sem a aderencia e o bom alvo
// (codigos da nota) e sem mercado/porte minimo/porte_alcanca (regua): sobre a empresa, so os trechos de setor/vende/publico e
// dos ganchos. Na 3a tentativa (2 reprovacoes pagas antes), sem os ganchos: o laco nao "procura" o sim do juiz.
export function paraCopy(p: Pessoa, semGanchos = false): Pessoa {
  const l = paraLastro(p ?? {});
  if (!l.empresa || typeof l.empresa !== "object") return l;
  const { mercado: _m, porte_minimo: _pm, porte_alcanca: _pa, ...emp } = l.empresa;
  if (emp.site && typeof emp.site === "object") {
    const { oferta: _o, bom_alvo: _b, ganchos, ...s } = emp.site;
    emp.site = semGanchos || !ganchos ? s : { ...s, ganchos };
  }
  return { ...l, empresa: emp };
}
// Os trechos da empresa que podem sustentar uma afirmacao da copy (o juiz cita UM; a edge confere que ele existe)
export const trechosDaEmpresa = (p: Pessoa): string[] => {
  const s = p?.empresa?.site;
  return !s || typeof s !== "object" ? [] : [s.setor, s.vende, s.publico, ...(Array.isArray(s.ganchos) ? s.ganchos : [])]
    .map((x) => x?.trecho).filter((t): t is string => typeof t === "string" && t.trim() !== "");
};
// m6 do review da 6.0: codigo interno nunca chega ao leigo (snake_case, campo do objeto, o "nivel" da aderencia, bom alvo, gancho)
export const CODIGO = /[\p{L}\p{N}]_[\p{L}\p{N}]|\b(?:empresa|site|pessoa|oferta)\.[a-z]|\bn[ií]vel (?:alt|m[eé]di|baix)[oa]\b|\bbom alvo\b|\bganchos?\b|\bader[eê]ncia\b/iu;
// M2 do review da 6.0: ano que ja passou dito como novidade ("lancaram a nova linha 2021") = fato_datado
const NOVIDADE = /\b(?:nov[oa]s?|novidade|acaba(?:m|ram|ou)? de|recente(?:mente)?|lan[cç](?:ou|aram|amento|a|am)|anunci(?:ou|aram)|estre(?:ou|aram)|new|recently|just|launch(?:ed|es)?|unveil(?:ed|s)?|announc(?:ed|es))\b/iu;
export function fatoDatado(t: string, ano = new Date().getUTCFullYear()): boolean {
  return t.split(/(?<=[.!?\u{2026}])\s+|\n+/u).some((f) => NOVIDADE.test(f) && [...f.matchAll(/\b(19\d\d|20\d\d)\b/g)].some((m) => Number(m[1]) < ano));
}

// O que cada `campo` de evidencia pode citar.
export function textosDoCampo(p: Pessoa, campo: string): string[] {
  const exp: Pessoa[] = Array.isArray(p.experiencia) ? p.experiencia : [];
  const emp: Pessoa = p.empresa && typeof p.empresa === "object" ? p.empresa : {};
  switch (campo) {
    case "site":        return textos(paraLastro(p).empresa?.site);
    case "cargo":       return textos([p.cargo, exp.map((e) => e?.cargo), p.headline]);
    case "empresa":     return textos([p.empresa_atual, emp.nome, exp.map((e) => e?.empresa)]);
    case "industria":   return textos([emp.industria]);
    case "porte":       return textos([emp.porte]);
    case "localidade":  return textos([p.localidade, emp.sede]);
    case "experiencia": return textos(exp);
    case "formacao":    return textos(p.formacao);
    case "competencia": return textos(p.competencias);
    case "headline":    return textos([p.headline]);
    default:            return [];
  }
}

const ABREV = new Set(["sr", "sra", "dr", "dra", "jr", "ltda", "inc", "co", "corp", "eng", "prof", "etc", "sa", "me", "eireli", "vs", "llc", "ltd"]);
// UMA frase: sem quebra de linha, sem ponto e virgula, e nenhum fim de frase (. ! ? ...) seguido de mais texto
// - salvo depois de abreviatura (Ltda., S.A., Dr.).
export function umaFrase(t: string): boolean {
  if (/[\r\n;]/.test(t)) return false;
  const re = /(\S*?)([.!?\u{2026}]+)\s+(?=\S)/gu;
  let m: RegExpExecArray | null;
  while ((m = re.exec(t)) !== null) {
    const antes = semAcento(m[1]).toLowerCase().replace(/^[^a-z0-9]+/, "");
    if (/^([a-z]\.)*[a-z]$/.test(antes) || ABREV.has(antes.replace(/\./g, ""))) continue;
    return false;
  }
  return true;
}

// Palavras comuns que abrem frase com maiuscula. A 1a palavra TAMBEM e conferida quando nao esta aqui: "Microsoft e o
// empregador..." reprova (review M1).
export const INICIOS = new Set([
  "a", "o", "as", "os", "um", "uma", "e", "esta", "este", "esse", "essa", "ele", "ela", "atua", "atuou", "trabalha",
  "trabalhou", "tem", "teve", "possui", "lidera", "liderou", "ocupa", "ocupou", "cargo", "perfil", "empresa", "sem", "nao",
  "nota", "pouca", "pouco", "boa", "bom", "forte", "alta", "alto", "baixa", "baixo", "media", "medio", "como", "com", "ha",
  "embora", "apesar", "apenas", "so", "hoje", "atualmente", "seu", "sua", "nenhum", "nenhuma", "falta", "faltam", "indica",
  "mostra", "aderencia", "experiencia", "historico", "formacao", "profissional", "gestor", "gestora", "lider", "na", "no",
  "em", "de", "do", "da", "para", "por", "pelo", "pela", "nas", "nos", "dos", "das", "sinal", "sinais", "dado", "dados",
  "demonstra", "mas", "porem", "ja", "foi", "era", "segundo", "conforme", "responsavel", "pessoa", "conexao", "trata",
  "parece", "pode", "atuando", "trabalhando", "liderando", "ocupando", "desde", "ainda", "tambem",
].map((x) => norm(x)));
// Sempre permitidos: a fonte, a propria Luby e os meses (data nao e fato sobre a pessoa; o ANO e conferido).
export const SEMPRE = ["linkedin", "luby", "janeiro", "fevereiro", "marco", "abril", "maio", "junho", "julho", "agosto",
  "setembro", "outubro", "novembro", "dezembro"].join(" ");
// O perfil vem em ingles e o texto em pt-BR: o pais escrito em portugues tem lastro (review M1, F1).
export const EQUIVALENTES: string[][] = [
  ["brasil", "brazil"], ["estados unidos", "united states", "eua", "usa"], ["reino unido", "united kingdom", "uk", "inglaterra", "england"],
  ["alemanha", "germany"], ["espanha", "spain"], ["franca", "france"], ["italia", "italy"], ["holanda", "netherlands"],
  ["irlanda", "ireland"], ["japao", "japan"], ["suica", "switzerland"],
];
export function expandir(corpus: string): string {
  const extra = EQUIVALENTES.filter((g) => g.some((x) => contem(corpus, x))).flat();
  return extra.length ? `${corpus} ${extra.join(" ")}` : corpus;
}

// Termo proprio sem lastro: palavra com maiuscula (inclusive a 1a, se nao for palavra comum de inicio), sigla ou numero
// que nao aparece no corpus PERMITIDO (o enriquecimento da pessoa + o nome da oferta + SEMPRE) - o vocabulario da OFERTA
// (CTO, COBOL, AWS...) nao entra: a justificativa fala da pessoa (review M1).
export function termosSemLastro(just: string, corpus: string): string[] {
  const toks = just.split(/\s+/).map((t) => t.replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, "")).filter(Boolean);
  const fora: string[] = [];
  toks.forEach((t, i) => {
    const sigla = /^[\p{Lu}\p{N}]{2,}$/u.test(t) && /\p{Lu}/u.test(t);
    const maiuscula = /\p{Lu}/u.test(t) && (i > 0 || !INICIOS.has(norm(t)));
    const entidade = /\p{N}/u.test(t) || sigla || maiuscula;
    if (!entidade) return;
    const n = norm(t);
    if (n && !n.split(" ").every((w) => contem(corpus, w))) fora.push(t);
  });
  return fora;
}

// Empresa de OUTRO perfil da rodada citada como nome proprio (comeca com maiuscula no texto).
export function empresaDeOutro(just: string, corpusPessoa: string, universo: string[]): string | null {
  const caso = semAcento(just).replace(/[^A-Za-z0-9]+/g, " ").trim();
  const baixo = ` ${caso.toLowerCase()} `;
  const orig = ` ${caso} `;
  for (const nome of universo) {
    const n = norm(nome);
    if (n.length < 4 || contem(corpusPessoa, n)) continue;
    let i = baixo.indexOf(` ${n} `);
    while (i >= 0) {
      if (/[A-Z0-9]/.test(orig[i + 1])) return nome;
      i = baixo.indexOf(` ${n} `, i + 1);
    }
  }
  return null;
}

export type Veredito =
  | { resultado: "ok"; nota: number; justificativa: string }
  | { resultado: "reprovado" | "sem_saida_util"; motivo: string };

// A barreira. `bruto` e o texto do modelo; nada daqui vai para log.
export function barreira(bruto: string, pessoa: Pessoa, oferta: unknown, universo: string[]): Veredito {
  const limpo = bruto.trim().replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "");
  if (!limpo) return { resultado: "sem_saida_util", motivo: "resposta_vazia" };
  let o: unknown;
  try { o = JSON.parse(limpo); } catch { return { resultado: "sem_saida_util", motivo: "json_invalido" }; }
  if (!o || typeof o !== "object" || Array.isArray(o)) return { resultado: "sem_saida_util", motivo: "formato_inesperado" };
  const s = o as Record<string, unknown>;
  if (!("nota" in s) || !("justificativa" in s)) return { resultado: "sem_saida_util", motivo: "campos_faltando" };

  if (typeof s.nota !== "number" || !Number.isInteger(s.nota) || s.nota < 0 || s.nota > 100) {
    return { resultado: "reprovado", motivo: "nota_fora_da_faixa" };
  }
  if (typeof s.justificativa !== "string" || s.justificativa.trim() === "") return { resultado: "reprovado", motivo: "justificativa_vazia" };
  const just = s.justificativa.trim();
  if (just.length > MAX_JUSTIFICATIVA) return { resultado: "reprovado", motivo: "justificativa_longa" };
  if (/\p{Extended_Pictographic}/u.test(just)) return { resultado: "reprovado", motivo: "formato_invalido" };
  if (!umaFrase(just)) return { resultado: "reprovado", motivo: "mais_de_uma_frase" };
  if (CODIGO.test(just)) return { resultado: "reprovado", motivo: "codigo_na_frase" };

  const ev = s.evidencias;
  if (!Array.isArray(ev) || ev.length === 0) return { resultado: "reprovado", motivo: "sem_evidencia" };
  // v8: o que prova e o LASTRO da pessoa (do site, o trecho - nunca o fato do gancho; v9: nem a URL)
  const pl = paraLastro(pessoa);
  for (const e of ev) {
    const campo = (e as Record<string, unknown>)?.campo;
    const valor = norm((e as Record<string, unknown>)?.valor);
    if (typeof campo !== "string" || !(CAMPOS as readonly string[]).includes(campo)) return { resultado: "reprovado", motivo: "evidencia_campo_invalido" };
    if (!valor || !textosDoCampo(pl, campo).some((t) => contem(norm(t), valor))) return { resultado: "reprovado", motivo: "evidencia_sem_lastro" };
  }

  const corpusPessoa = expandir(norm(textos(pl).join(" | ")));
  const nomeOferta = norm(String((oferta as Record<string, unknown> | null)?.name ?? ""));
  if (termosSemLastro(just, `${corpusPessoa} ${nomeOferta} ${SEMPRE}`).length > 0) return { resultado: "reprovado", motivo: "termo_sem_lastro" };
  if (empresaDeOutro(just, corpusPessoa, universo)) return { resultado: "reprovado", motivo: "empresa_de_outro_perfil" };
  return { resultado: "ok", nota: s.nota, justificativa: just };
}

// ---------------------------------------------------------------- OpenRouter
export function esquema() {
  return {
    type: "json_schema",
    json_schema: {
      name: "nota_de_aderencia",
      strict: true,
      schema: {
        type: "object",
        properties: {
          nota: { type: "integer" },
          justificativa: { type: "string" },
          evidencias: {
            type: "array",
            items: {
              type: "object",
              properties: { campo: { type: "string", enum: [...CAMPOS] }, valor: { type: "string" } },
              required: ["campo", "valor"],
              additionalProperties: false,
            },
          },
        },
        required: ["nota", "justificativa", "evidencias"],
        additionalProperties: false,
      },
    },
  };
}

// O 404 do OpenRouter tem TRES causas, e cada uma tem remedio diferente (licao do poller IMAP: diagnostico
// errado e pior que nenhum): o modelo saiu do ar; nenhum provedor aceita a politica de dados (data_collection
// deny); nenhum provedor aceita os parametros (saida estruturada). Decide-se pela mensagem do proprio provedor.
export function classifyOpenRouter(status: number, msg = ""): string {
  // 403 de MODERACAO e sobre o texto de UMA pessoa, nao sobre a chave (review M2): resultado da pessoa, nao para tudo
  if (status === 403 && /moderat|flagged|guardrail|\[reasons\]/i.test(msg)) return "moderacao";
  if (status === 401 || status === 403) return "chave_recusada";
  if (status === 402) return "sem_credito";
  if ((status === 404 || status === 400) && /data.?(policy|collection)|privacy|zdr/i.test(msg)) return "politica_de_dados";
  if ((status === 404 || status === 400) && /parameter|structured|response.?format|json.?schema/i.test(msg)) return "parametros_nao_suportados";
  if (status === 404) return "modelo_indisponivel";
  if (status === 408) return "openrouter_sem_resposta";
  if (status === 429) return "http_429";
  // 503 de ROTEAMENTO: nenhum provedor atende o pedido (politica de dados ou parametros) - configuracao, nao "tente depois"
  if (status === 503 && /routing requirements|no available model provider/i.test(msg)) {
    return /data|privacy|zdr/i.test(msg) ? "politica_de_dados" : "parametros_nao_suportados";
  }
  if (status >= 500) return "http_5xx";
  return "pedido_recusado";
}

export type Preco = { entrada: number; saida: number };
// O custo da chamada: usage.cost (USD) quando vem; senao, estimado PARA CIMA pelo maior preco dos provedores do modelo
// (capacidades) ou, sem ele, pelo preco teto. Nunca zero.
export function custoDa(data: Record<string, unknown> | null, promptChars: number, preco: Preco = PRECO_TETO, maxTokens = MAX_TOKENS) {
  const u = (data?.usage ?? null) as Record<string, unknown> | null;
  const tin = Number.isInteger(u?.prompt_tokens) ? Number(u!.prompt_tokens) : null;
  const tout = Number.isInteger(u?.completion_tokens) ? Number(u!.completion_tokens) : null;
  const c = u?.cost;
  if (typeof c === "number" && Number.isFinite(c) && c >= 0) return { cost: c, tokens_in: tin, tokens_out: tout, estimado: false };
  const est = (tin ?? Math.ceil(promptChars / 3)) * preco.entrada + (tout ?? maxTokens) * preco.saida;
  return { cost: est, tokens_in: tin, tokens_out: tout, estimado: true };
}

// `temperature: null` = o campo NAO vai no pedido. Quem decide e o que os provedores do modelo aceitam (capacidades),
// nao o banco: o Haiku 5.5 nao aceita `temperature` em provedor nenhum, e com require_parameters o OpenRouter
// devolve 404 "No endpoints found that can handle the requested parameters" (medido em 15/10).
type Cfg = { id?: string; model: string; temperature: number | null; prompt: string; raciocinio?: boolean; preco?: Preco };

export const OPENROUTER_MODELS = "https://openrouter.ai/api/v1/models";
export const CAPACIDADES_TIMEOUT_MS = 10_000;

// O que os provedores do modelo aceitam, pela rota PUBLICA do OpenRouter (sem chave), ANTES de reservar qualquer
// pessoa: modelo fora do ar ou sem provedor com saida estruturada param aqui, sem custo e sem fila mexida.
export async function capacidades(model: string): Promise<{ temperatura: boolean; raciocinio: boolean; preco: Preco } | { falha: Falha }> {
  let r: Response;
  let t: string;
  try {
    r = await fetch(`${OPENROUTER_MODELS}/${model}/endpoints`, { signal: AbortSignal.timeout(CAPACIDADES_TIMEOUT_MS) });
    t = await r.text();
  } catch (e) {
    const name = (e as { name?: string })?.name ?? "";
    return { falha: { motivo: name === "TimeoutError" || name === "AbortError" ? "openrouter_sem_resposta" : "falha_de_rede", detalhe: { passo: "capacidades" } } };
  }
  if (r.status === 404) return { falha: { motivo: "modelo_indisponivel", detalhe: { modelo: model, passo: "capacidades" } } };
  if (!r.ok) return { falha: { motivo: classifyOpenRouter(r.status), detalhe: { http: r.status, passo: "capacidades" } } };
  let eps: unknown;
  try { eps = (JSON.parse(t) as { data?: { endpoints?: unknown } })?.data?.endpoints; } catch { eps = null; }
  if (!Array.isArray(eps)) return { falha: { motivo: "resposta_inesperada", detalhe: { passo: "capacidades" } } };
  const params = (e: unknown) => new Set(Array.isArray((e as { supported_parameters?: unknown })?.supported_parameters)
    ? (e as { supported_parameters: string[] }).supported_parameters : []);
  const capaz = (e: unknown) => { const p = params(e); return p.has("structured_outputs") && p.has("response_format"); };
  const estruturados = eps.filter(capaz).map(params);
  if (estruturados.length === 0) {
    return { falha: { motivo: eps.length === 0 ? "modelo_indisponivel" : "parametros_nao_suportados", detalhe: { modelo: model, passo: "capacidades", provedores: eps.length } } };
  }
  // o MAIOR preco entre os provedores que servem o pedido: a estimativa de custo (quando usage.cost nao vem) e para cima
  const precos = (eps.filter(capaz) as { pricing?: Record<string, unknown> }[])
    .map((e) => ({ entrada: Number(e.pricing?.prompt), saida: Number(e.pricing?.completion) }))
    .filter((x) => Number.isFinite(x.entrada) && Number.isFinite(x.saida) && x.entrada > 0 && x.saida > 0);
  const preco = precos.length
    ? { entrada: Math.max(...precos.map((x) => x.entrada)), saida: Math.max(...precos.map((x) => x.saida)) }
    : PRECO_TETO;
  return { temperatura: estruturados.some((p) => p.has("temperature")), raciocinio: estruturados.every((p) => p.has("reasoning")), preco };
}
type Chamada =
  | { kind: "pago"; conteudo: string; model: string; cost: number; tokens_in: number | null; tokens_out: number | null; estimado: boolean; cortada: boolean }
  // pago = a chamada pode ter sido cobrada sem devolver nada util (timeout de pedido nao-streaming, 200 sem choices):
  // o OpenRouter cobra a resposta inteira mesmo com o pedido abortado (review M2). custo = estimado para cima.
  | { kind: "erro"; motivo: string; http?: number; mensagem?: string; pago?: boolean; custo?: number };

export function render(prompt: string, oferta: unknown, pessoa: unknown): string {
  return prompt.replace("{{oferta}}", JSON.stringify(oferta, null, 1)).replace("{{pessoa}}", JSON.stringify(pessoa, null, 1));
}
export function renderJuiz(prompt: string, pessoa: unknown, justificativa: string): string {
  return prompt.replace("{{pessoa}}", JSON.stringify(pessoa, null, 1)).replace("{{justificativa}}", justificativa);
}

export function esquemaJuiz() {
  return {
    type: "json_schema",
    json_schema: {
      name: "afirmacoes_sem_lastro",
      strict: true,
      schema: {
        type: "object",
        properties: { sem_lastro: { type: "array", items: { type: "string" } } },
        required: ["sem_lastro"],
        additionalProperties: false,
      },
    },
  };
}

// A resposta do juiz: a lista (vazia = nada sem lastro) ou null se ilegivel. O texto da lista NUNCA sai daqui (LGPD).
export function lerJuiz(bruto: string): string[] | null {
  const limpo = bruto.trim().replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "");
  try {
    const o = JSON.parse(limpo) as { sem_lastro?: unknown };
    if (!o || typeof o !== "object" || !Array.isArray(o.sem_lastro)) return null;
    return o.sem_lastro.filter((x): x is string => typeof x === "string" && x.trim() !== "");
  } catch {
    return null;
  }
}

async function chamar(key: string, cfg: Cfg, conteudo: string, formato: unknown, maxTokens: number, timeoutMs: number, reg: RegCx | null = null): Promise<Chamada> {
  const preco = cfg.preco ?? PRECO_TETO;
  const estimado = () => Math.ceil(conteudo.length / 3) * preco.entrada + maxTokens * preco.saida;
  let r: Response;
  let t: string;
  try {
    r = await fetch(OPENROUTER, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${key}`,
        "Content-Type": "application/json",
        "HTTP-Referer": "https://outboundmachine.luby.com.br",
        "X-Title": "Luby Outbound Machine",
      },
      body: JSON.stringify({
        model: cfg.model,
        ...(cfg.temperature === null ? {} : { temperature: cfg.temperature }),
        max_tokens: maxTokens,
        // raciocinio curto e FORA da resposta (o texto do raciocinio pode citar o perfil - LGPD - e nao serve a ninguem)
        ...(cfg.raciocinio ? { reasoning: { effort: "low", exclude: true } } : {}),
        response_format: formato,
        // LGPD: FIXO. O perfil e dado pessoal de terceiro; require_parameters tira provedor sem saida estruturada.
        provider: { data_collection: "deny", require_parameters: true },
        messages: [{ role: "user", content: conteudo }],
      }),
      signal: AbortSignal.timeout(timeoutMs),
    });
    t = await r.text();
  } catch (e) {
    if (reg) registrarChamadaIA(reg.sb, ACTOR, cfg.id, cfg.model, registroDaExcecaoIA(e), maxTokens, reg.ref);
    const name = (e as { name?: string })?.name ?? "";
    // silencio depois de enviado: cobrado (pedido nao-streaming); falha de rede: nao chegou
    return name === "TimeoutError" || name === "AbortError"
      ? { kind: "erro", motivo: "openrouter_sem_resposta", pago: true, custo: estimado() }
      : { kind: "erro", motivo: "falha_de_rede" };
  }
  if (reg) registrarRespostaIA(reg.sb, ACTOR, cfg.id, cfg.model, r.status, t, r, maxTokens, reg.ref);
  if (!r.ok) {
    // So a mensagem de erro do PROVEDOR (o que ele recusou), cortada - nunca o pedido, que leva o perfil.
    let mensagem = "";
    try {
      const er = (JSON.parse(t) as { error?: { message?: unknown; metadata?: { reasons?: unknown } } })?.error;
      mensagem = String(er?.message ?? "") + (er?.metadata?.reasons ? " [reasons]" : "");
    } catch { mensagem = ""; }
    mensagem = mensagem.replace(/\s+/g, " ").slice(0, 200);
    return { kind: "erro", motivo: classifyOpenRouter(r.status, mensagem), http: r.status, mensagem };
  }
  let data: Record<string, unknown> | null = null;
  try { data = t ? JSON.parse(t) : null; } catch { return { kind: "erro", motivo: "resposta_inesperada", http: r.status, pago: true, custo: estimado() }; }
  const choices = data?.choices;
  // 200 sem choices: o OpenRouter usa para erro DURANTE a geracao (o provedor pode ja ter cobrado) - pago, estimado
  if (!Array.isArray(choices) || choices.length === 0) {
    return { kind: "erro", motivo: "resposta_inesperada", http: r.status, pago: true, custo: custoDa(data, conteudo.length, preco, maxTokens).cost };
  }
  const c = custoDa(data, conteudo.length, preco, maxTokens);
  // deno-lint-ignore no-explicit-any
  const msg = String((choices[0] as any)?.message?.content ?? "");
  // deno-lint-ignore no-explicit-any
  const fim = String((choices[0] as any)?.finish_reason ?? "");
  // conteudo vazio porque o limite de saida acabou: e configuracao, nao a pessoa
  const cortada = msg.trim() === "" && (fim === "length" || (c.tokens_out !== null && c.tokens_out >= maxTokens));
  return { kind: "pago", conteudo: msg, model: String(data?.model ?? cfg.model), cost: c.cost, tokens_in: c.tokens_in, tokens_out: c.tokens_out, estimado: c.estimado, cortada };
}

// supabase-js NAO lanca em erro de PostgREST: devolve {data:null, error}. Mesma regra da ob-cx-list/enrich.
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

// ---------------------------------------------------------------- contexto
type Ctx = {
  // deno-lint-ignore no-explicit-any
  sb: any;
  key: string;
  t0: number;
  now: () => number;
  vigentes?: Record<string, unknown>;
};
const semTempo = (c: Ctx) => c.now() - c.t0 > TIME_BUDGET_MS;

async function rpc(c: Ctx, nome: string, args: Record<string, unknown>): Promise<{ data: Record<string, unknown> | null; falha: Falha | null }> {
  const { data, error } = await c.sb.rpc(nome, args);
  return error ? { data: null, falha: rpcFailure(error) } : { data: data ?? null, falha: null };
}

function falhar(roundId: string | null, f: Falha, extra: Record<string, unknown> = {}, action = "score"): Response {
  const regra = FALHAS[f.motivo] ?? FALHAS.db_erro;
  console.warn("ob-cx-ai: falhou", JSON.stringify({ action, round_id: roundId, motivo: f.motivo, natureza: regra.natureza, detalhe: f.detalhe ?? null }));
  return j({
    ok: false, action, round_id: roundId, motivo: f.motivo, natureza: regra.natureza, o_que_fazer: regra.o_que_fazer,
    detalhe: f.detalhe ?? null, processados: null, restantes: null, reinvocar: false, custo: null, ...extra,
  }, regra.http);
}

// v8: o prompt de cada USO vem do ponteiro (ob_cx_prompts_vigentes, 048/050), lido uma vez por chamada. Uso sem id valido =
// prompt_ausente: nunca um id padrao em silencio (a licao do catch vazio). v9 (m2 do review da 6.0): o id tem o PREFIXO do uso
// (score -> ob_cx_score_vN; nada de score -> ob_cx_copy_v2, que tambem tem {{oferta}} e {{pessoa}}).
export const PREFIXO: Record<string, string> = { score: "score", score_juiz: "score_juiz", voz: "voice", copy: "copy", copy_juiz: "copy_juiz" };
async function lerUmPrompt(c: Ctx, uso: string, marcadores: string[]): Promise<{ cfg: Cfg | null; falha: Falha | null }> {
  if (!c.vigentes) {
    const v = await rpc(c, "ob_cx_prompts_vigentes", {});
    if (v.falha) return { cfg: null, falha: v.falha };
    c.vigentes = (v.data ?? {}) as Record<string, unknown>;
  }
  const id = c.vigentes[uso];
  if (typeof id !== "string" || !new RegExp(`^ob_cx_${PREFIXO[uso]}_v[0-9]{1,3}$`).test(id)) {
    return { cfg: null, falha: { motivo: "prompt_ausente", detalhe: { uso, ponteiro: "ob_cx_prompts_vigentes" } } };
  }
  const p = await c.sb.from("prompts").select("prompt").eq("id", id).maybeSingle();
  if (p.error) return { cfg: null, falha: rpcFailure(p.error) };
  const k = await c.sb.from("prompt_configs").select("llm_model, temperature, active").eq("prompt_id", id).maybeSingle();
  if (k.error) return { cfg: null, falha: rpcFailure(k.error) };
  if (!p.data?.prompt || !k.data?.llm_model || k.data.active !== true || marcadores.some((m) => !p.data.prompt.includes(m))) {
    return { cfg: null, falha: { motivo: "prompt_ausente", detalhe: { uso, prompt_id: id } } };
  }
  return { cfg: { id, model: String(k.data.llm_model), temperature: Number(k.data.temperature ?? 0), prompt: String(p.data.prompt) }, falha: null };
}

// Os dois prompts (o da nota e o do juiz) e as capacidades de cada modelo, ANTES de reservar qualquer pessoa.
async function lerPrompts(c: Ctx): Promise<{ score: Cfg; juiz: Cfg } | { falha: Falha }> {
  const s = await lerUmPrompt(c, "score", ["{{oferta}}", "{{pessoa}}"]);
  if (s.falha) return { falha: s.falha };
  const jz = await lerUmPrompt(c, "score_juiz", ["{{pessoa}}", "{{justificativa}}"]);
  if (jz.falha) return { falha: jz.falha };
  const vistas = new Map<string, Awaited<ReturnType<typeof capacidades>>>();
  for (const cfg of [s.cfg!, jz.cfg!]) {
    if (!vistas.has(cfg.model)) vistas.set(cfg.model, await capacidades(cfg.model));   // uma consulta por modelo
    const cap = vistas.get(cfg.model)!;
    if ("falha" in cap) return { falha: cap.falha };
    // o modelo nao aceita temperature: o campo nao vai (a nota deixa de ser reprodutivel por temperatura 0)
    if (!cap.temperatura) cfg.temperature = null;
    cfg.raciocinio = cap.raciocinio;
    cfg.preco = cap.preco;
  }
  return { score: s.cfg!, juiz: jz.cfg! };
}

type Resultado = Record<string, unknown>;

type Saida = { r: Resultado; erro: string | null; detalhe?: Record<string, unknown> };
const soma = (a: number | null, b: number | null) => (a === null && b === null ? null : (a ?? 0) + (b ?? 0));

async function pontuarUm(c: Ctx, conf: Cfg, juiz: Cfg, oferta: unknown, universo: string[], item: Record<string, unknown>): Promise<Saida> {
  // v8: a nota e o juiz veem o LASTRO da pessoa (do site, os trechos - o fato do gancho nao e prova)
  const pessoa = paraLastro((item.pessoa ?? {}) as Pessoa);
  const id = item.item_id;
  const ch = await chamar(c.key, conf, render(conf.prompt, oferta, pessoa), esquema(), MAX_TOKENS, LLM_TIMEOUT_MS, { sb: c.sb, ref: id });
  if (ch.kind === "erro") {
    // moderacao: o texto desta pessoa, contado como tentativa (nao custou: o provedor recusou a entrada)
    if (ch.motivo === "moderacao") {
      return { r: { item_id: id, resultado: "reprovado", motivo: "moderacao", model: conf.model, tokens_in: null, tokens_out: null, cost_usd: 0, custo_estimado: false }, erro: null };
    }
    // silencio ou 200 sem choices: PAGO e contado (review M2) - sem laco de liberado pagando sem registro
    if (ch.pago) {
      return { r: { item_id: id, resultado: "sem_saida_util", motivo: "sem_resposta_paga", model: conf.model, tokens_in: null, tokens_out: null, cost_usd: ch.custo, custo_estimado: true }, erro: null };
    }
    return { r: { item_id: id, resultado: "liberado" }, erro: ch.motivo, detalhe: { http: ch.http ?? null, mensagem_do_provedor: ch.mensagem || null, modelo: conf.model } };
  }
  const base = { item_id: id, model: ch.model, tokens_in: ch.tokens_in, tokens_out: ch.tokens_out, cost_usd: ch.cost, custo_estimado: ch.estimado };
  // paga e registrada, mas com o motivo que o banco NAO conta como tentativa da pessoa (022) - o laco decide se e de
  // configuracao (metade do lote ou mais) ou desta pessoa (perfil grande: vira resposta_longa_demais, contada)
  if (ch.cortada) return { r: { ...base, resultado: "sem_saida_util", motivo: "saida_cortada" }, erro: "saida_cortada", detalhe: { tokens_saida: ch.tokens_out, limite: MAX_TOKENS, modelo: conf.model } };
  const v = barreira(ch.conteudo, pessoa, oferta, universo);
  if (v.resultado !== "ok") return { r: { ...base, resultado: v.resultado, motivo: v.motivo }, erro: null };

  // O JUIZ: lista as afirmacoes da justificativa que a PESSOA nao sustenta. Lista nao vazia reprova.
  const jz = await chamar(c.key, juiz, renderJuiz(juiz.prompt, pessoa, v.justificativa), esquemaJuiz(), MAX_TOKENS_JUIZ, JUIZ_TIMEOUT_MS, { sb: c.sb, ref: id });
  if (jz.kind === "erro") {
    // o juiz nao respondeu: a nota NAO vale sem ele (paga e registrada, nao conta tentativa da pessoa - 023)
    const extra = jz.pago ? (jz.custo ?? 0) : 0;
    return {
      r: { ...base, cost_usd: ch.cost + extra, custo_estimado: ch.estimado || !!jz.pago, resultado: "sem_saida_util", motivo: "juiz_indisponivel" },
      erro: PARA_TUDO.has(jz.motivo) ? jz.motivo : null,
      detalhe: { passo: "juiz", http: jz.http ?? null, mensagem_do_provedor: jz.mensagem || null, modelo: juiz.model },
    };
  }
  const tot = { ...base, cost_usd: ch.cost + jz.cost, tokens_in: soma(ch.tokens_in, jz.tokens_in), tokens_out: soma(ch.tokens_out, jz.tokens_out), custo_estimado: ch.estimado || jz.estimado };
  const lista = jz.cortada ? null : lerJuiz(jz.conteudo);
  if (lista === null) return { r: { ...tot, resultado: "sem_saida_util", motivo: "juiz_indisponivel" }, erro: null };
  if (lista.length > 0) return { r: { ...tot, resultado: "reprovado", motivo: "juiz_sem_lastro" }, erro: null };
  return { r: { ...tot, resultado: "ok", nota: v.nota, justificativa: v.justificativa }, erro: null };
}

// ---------------------------------------------------------------- score
async function acaoScore(c: Ctx, roundId: string, dryRun: boolean, limite: number): Promise<Response> {
  const tot = { processados: 0, pontuados: 0, reprovados: 0, sem_saida_util: 0, liberados: 0, esgotados: 0, chamadas: 0, usd: 0 };
  const motivos: Record<string, number> = {};
  const soma = (a: Record<string, unknown>) => {
    tot.pontuados += Number(a.pontuados ?? 0); tot.reprovados += Number(a.reprovados ?? 0);
    tot.sem_saida_util += Number(a.sem_saida_util ?? 0); tot.liberados += Number(a.liberados ?? 0);
    tot.esgotados += Number(a.esgotados ?? 0); tot.chamadas += Number(a.chamadas_pagas ?? 0); tot.usd += Number(a.custo_usd ?? 0);
    for (const [k, n] of Object.entries((a.motivos ?? {}) as Record<string, number>)) motivos[k] = (motivos[k] ?? 0) + Number(n);
  };
  const resumo = (extra: Record<string, unknown>) => ({
    processados: tot.processados, pontuados: tot.pontuados, reprovados: tot.reprovados, sem_saida_util: tot.sem_saida_util,
    liberados: tot.liberados, esgotados: tot.esgotados,
    custo: { chamadas: tot.chamadas, usd: Math.round(tot.usd * 10000) / 10000 }, motivos, ...extra,
  });

  // dry_run: so a foto - quantos faltam e a projecao pelo historico. Nenhuma chamada ao modelo.
  if (dryRun) {
    const s = await rpc(c, "ob_cx_score_claim", { p_round_id: roundId, p_limit: 1, p_actor: ACTOR, p_dry_run: true });
    if (s.falha) return falhar(roundId, s.falha);
    const d = s.data!;
    const hist = (d.historico ?? {}) as Record<string, unknown>;
    const medio = typeof hist.custo_medio_usd === "number" ? hist.custo_medio_usd : null;
    return j({
      ok: true, action: "score", round_id: roundId, dry_run: true, fase: d.fase, processados: 0,
      restantes: d.a_pontuar, em_voo: d.em_voo, reinvocar: false, corte: { corte: d.corte },
      custo: { chamadas: 0, usd: 0, projetado_usd: medio === null ? null : Math.round(Number(d.a_pontuar) * medio * 1.3 * 10000) / 10000,
               base_da_projecao: medio === null ? "sem_historico" : `media de ${hist.chamadas} chamadas pagas, +30% de tentativas` },
      ms: c.now() - c.t0,
    });
  }

  if (!Deno.env.get("OPENROUTER_API_KEY")) registrarChamadaIA(c.sb, ACTOR, null, null, registroSemChamadaIA("secret_ausente"), null, null);
  const key = Deno.env.get("OPENROUTER_API_KEY");
  if (!key) return falhar(roundId, { motivo: "secret_ausente", detalhe: { segredo: "OPENROUTER_API_KEY" } });
  c.key = key;
  const pr = await lerPrompts(c);
  if ("falha" in pr) return falhar(roundId, pr.falha);
  const u = await rpc(c, "ob_cx_score_universo", { p_round_id: roundId });
  if (u.falha) return falhar(roundId, u.falha);
  const universo = (Array.isArray(u.data) ? u.data : []) as string[];

  let restantes: unknown = null;
  let emVoo: unknown = null;
  let fase: unknown = null;
  let parou: Falha | null = null;
  let rodou = false;
  while (tot.processados < limite && !semTempo(c)) {
    rodou = true;
    const cl = await rpc(c, "ob_cx_score_claim", { p_round_id: roundId, p_limit: Math.min(LOTE, limite - tot.processados), p_actor: ACTOR, p_dry_run: false });
    if (cl.falha) { parou = cl.falha; break; }
    fase = cl.data!.fase;
    restantes = cl.data!.a_pontuar;
    emVoo = cl.data!.em_voo;
    const itens = (cl.data!.itens ?? []) as Record<string, unknown>[];
    if (itens.length === 0) break;
    const oferta = cl.data!.oferta;

    const saidas = await Promise.all(itens.map((it) => pontuarUm(c, pr.score, pr.juiz, oferta, universo, it)));
    // Saida cortada em POUCOS do lote e da pessoa (perfil grande), nao da configuracao: conta como tentativa dela (review M2).
    const nCort = saidas.filter((s) => s.erro === "saida_cortada").length;
    if (nCort > 0 && nCort * 2 < itens.length) {
      for (const s of saidas) if (s.erro === "saida_cortada") { s.r.motivo = "resposta_longa_demais"; s.erro = null; }
    }
    // v9 (m2 do review da 6.0): o prompt usado vai no evento do lote (052b) - a medida se atribui pelo registro, nao pelo relogio
    const prompts = { score: pr.score.id, score_juiz: pr.juiz.id };
    const args = { p_round_id: roundId, p_claim_id: cl.data!.claim_id, p_results: saidas.map((s) => ({ ...s.r, prompts })), p_actor: ACTOR, p_dry_run: false };
    let ap = await rpc(c, "ob_cx_score_apply", args);
    if (ap.falha) ap = await rpc(c, "ob_cx_score_apply", args);   // uma repeticao
    if (ap.falha) {
      // O lote nao entrou, mas as chamadas JA FORAM PAGAS: o custo vai para a rodada pelo caminho sem item, e a resposta
      // diz quanto ficou sem registro (review M2). Nada disso some.
      const pagas = saidas.map((s) => s.r).filter((r) => r.resultado !== "liberado");
      const regs = await Promise.all(pagas.map((r) => rpc(c, "ob_cx_ai_cost_record", {
        p_round_id: roundId, p_purpose: "score", p_model: r.model, p_tokens_in: r.tokens_in, p_tokens_out: r.tokens_out,
        p_cost_usd: r.cost_usd, p_actor: ACTOR, p_dry_run: false,
      })));
      const usd = (f: (i: number) => boolean) => Math.round(pagas.reduce((acc: number, r, i) => acc + (f(i) ? Number(r.cost_usd) : 0), 0) * 1e6) / 1e6;
      parou = { motivo: ap.falha.motivo, detalhe: { ...(ap.falha.detalhe ?? {}), passo: "apply",
        custo_registrado_fora_do_lote_usd: usd((i) => !regs[i].falha), custo_nao_registrado_usd: usd((i) => !!regs[i].falha) } };
      break;
    }
    soma(ap.data!);
    tot.processados += itens.length;
    restantes = ap.data!.restantes;
    emVoo = ap.data!.em_voo;

    const erros = saidas.map((s) => s.erro).filter((e): e is string => e !== null);
    const fatal = saidas.find((s) => s.erro !== null && PARA_TUDO.has(s.erro));
    if (fatal) { parou = { motivo: fatal.erro!, detalhe: fatal.detalhe }; break; }
    // O lote INTEIRO caiu em erro passageiro: parar aqui (a reserva ja foi devolvida pelo apply).
    if (erros.length === itens.length) { parou = { motivo: erros[0], detalhe: saidas[0].detalhe }; break; }
    // O lote INTEIRO pago e sem saida aproveitavel: erro sistematico (modelo, prompt), nao das pessoas. Parar aqui gasta
    // UMA tentativa de cada; seguir gastaria as 3 de todo mundo no mesmo erro (o que a integracao de 15/10 fez).
    const ssu = saidas.map((s) => s.r).filter((r) => r.resultado === "sem_saida_util");
    if (itens.length >= LOTE_MIN_PARADA && ssu.length === itens.length) {
      parou = { motivo: "sem_saida_util_em_lote", detalhe: { motivo: ssu[0].motivo, lote: itens.length } };
      break;
    }
  }

  if (parou) {
    // silencio e juiz fora do ar sao passageiros: chamar de novo gasta no maximo as tentativas que restam
    const passageiro = FALHAS[parou.motivo]?.natureza === "transitorio"
      || (parou.motivo === "sem_saida_util_em_lote" && ["sem_resposta_paga", "juiz_indisponivel"].includes(String(parou.detalhe?.motivo)));
    return falhar(roundId, parou, { ...resumo({}), dry_run: false, restantes, em_voo: emVoo, reinvocar: passageiro });
  }

  // Ninguem mais na fila nem em voo: fecha a pontuacao (corte por nota + fase 'pontuada').
  let corte: Record<string, unknown> | null = null;
  if (Number(restantes) === 0 && Number(emVoo ?? 0) === 0) {
    const f = await rpc(c, "ob_cx_score_finish", { p_round_id: roundId, p_actor: ACTOR, p_dry_run: false });
    if (f.falha) return falhar(roundId, f.falha, { ...resumo({}), dry_run: false, restantes, em_voo: emVoo });
    corte = f.data;
    fase = f.data?.fase ?? fase;
  }
  return j({
    ok: true, action: "score", round_id: roundId, dry_run: false, fase,
    ...resumo({ modelo: { id: pr.score.model, temperatura: pr.score.temperature }, juiz: { id: pr.juiz.model }, prompts: { nota: pr.score.id, juiz: pr.juiz.id } }),
    restantes, em_voo: emVoo, reinvocar: corte === null && (!rodou || Number(restantes ?? 0) > 0), corte, ms: c.now() - c.t0,
  });
}

// ================================================================ voz e copy (tarefa 6.0)
//
//   voice {round_id, exemplos?: string[], refazer?: bool, dry_run?}
//     -> {ok, action, dry_run, reuso, voice_id, status, cartao, origem, custo}
//     O CARTAO DE VOZ da conta da rodada (RF-23): posts da PROPRIA conta pela Unipile (uma leitura, reservada por
//     ob_li_reserve_read - o balde de leitura da conta) + os exemplos que o dono cola. Sem post => cartao so com os
//     exemplos (nao e erro); sem post E sem exemplo => sem_material_de_voz (a voz nunca e inventada).
//     Aprovado uma vez e REUSADO: com cartao aprovado (ou rascunho, sem exemplo novo) a acao devolve o que existe sem
//     ler nem pagar nada (refazer:true constroi outro). dry_run TRUE por padrao: so diz o que faria.
//     A APROVACAO nao e daqui: e gesto humano (a skill mostra o cartao e espera o "sim" - ob_cx_voice_approve).
//     Os posts vao ao modelo e NAO sao guardados (ob_cx_voices.source so tem contagens).
//
//   copy {round_id, toques?, limite_caracteres?, dry_run?, limite?}
//     -> {ok, action, dry_run, fase, processados, escritos, reprovados, sem_saida_util, liberados, esgotados,
//         recusados_no_banco, restantes, em_voo, reinvocar, concluiu, custo, motivos}
//     O COPY INDIVIDUAL (RF-24): uma chamada ao redator por pessoa escreve as N mensagens dela, contra o offer_snapshot
//     e o voice_snapshot CONGELADOS da rodada, so com o enriquecimento (nunca os posts da conexao - RF-09). toques e
//     limite_caracteres vao na PRIMEIRA chamada (ob_cx_copy_start fixa os dois). dry_run TRUE por padrao.
//     A BARREIRA (RF-25), antes de qualquer texto chegar ao usuario, em duas camadas:
//       1) DETERMINISTICA: a forma (N mensagens, em ordem); {{nome}} so com nome disponivel; a REGRA DE FORMATO
//          (formatoCopy = ob_cx_copy_formato do banco: vazio, controle, emoji, teto, placeholder, hashtag, simbolo de
//          formula); e mais, so para texto da IA: CR, link, lista (folheto), frase de quem nao se conhece, historia em
//          comum inventada, idioma da rodada, termo proprio (maiuscula fora do inicio de frase, sigla, numero) sem
//          lastro na pessoa + oferta, e empresa de OUTRO perfil da rodada.
//       2) O JUIZ (ob_cx_copy_juiz_v1): lista as afirmacoes sobre a pessoa sem lastro e marca estranho, historia
//          inventada, folheto e idioma. Lista nao vazia ou marca = reprovado.
//     Reprovado VOLTA A FILA (tentativa paga; na 3a, sem_dado/copy_sem_lastro). Nunca conserto silencioso.
//     Nenhum CAMPO de nome vai ao modelo: o redator escreve {{nome}} e a edge troca pelo primeiro nome DEPOIS das duas
//     camadas (a regra de formato roda no texto final, com o nome). A headline vai como esta (pode trazer o sobrenome).
//   v7 (review da 6.0, com a 025d): o JUIZ que nao responde nao e mais laco pago - 403 de moderacao do juiz e
//     reprovacao da pessoa (moderacao, contada); juiz CORTADO para tudo (saida_cortada); juiz ilegivel continua
//     juiz_indisponivel, mas o banco tem teto (3 -> sem_dado/ia_indisponivel, etapa copy_juiz) e recua a reserva.
//     Link: dominio solto que esta no texto da pessoa (ASP.NET) e lastro; encurtador (bit.ly, lnkd.in) reprova
//     (temLink). Emoji do plano basico e invisiveis entram na regra de formato (as duas). Voz aprovada + exemplos sem
//     refazer devolve exemplos_ignorados e um aviso.
export const COPY_LOTE = 5;
export const COPY_LIMITE_PADRAO = 100;
// Parede ~150 s: checado ANTES de cada lote; depois: claim 15 + redator 40 + juiz 20 + apply 15 + (apply de novo 15 |
// custo fora do lote 15) = 105 -> 25 + 105 = 130 < 150.
export const COPY_TIME_BUDGET_MS = 25_000;
export const COPY_TIMEOUT_MS = 40_000;
export const COPY_MAX_TOKENS = 3000;
export const COPY_JUIZ_MAX_TOKENS = 1200;
// Voz: prompts 15+15 + capacidades 10 + reserva 15 + Unipile 15 + modelo 60 + custo 15 + gravar 15 = 140 < 150.
export const VOZ_TIMEOUT_MS = 60_000;
export const VOZ_MAX_TOKENS = 3000;
export const UNIPILE_TIMEOUT_MS = 15_000;
export const POSTS_PEDIDOS = 20;
export const POSTS_USADOS = 15;
export const POST_MAX_CHARS = 1500;
export const EXEMPLOS_MAX = 10;
export const EXEMPLO_MAX_CHARS = 2000;
export const EXEMPLOS_TOTAL_MAX = 12000;
// Estimativa de partida para o dry_run do copy sem historico (redator Sonnet 5.5 + juiz Haiku 5.5, por pessoa).
export const COPY_ESTIMATIVA_USD = 0.02;
export const VOZ_ESTIMATIVA_USD = 0.05;
export const CARTAO_CHAVES = ["tom", "tratamento", "abertura", "fechamento", "tamanho", "vocabulario", "evita", "exemplos_de_frase"] as const;

const semTempoCopy = (c: Ctx) => c.now() - c.t0 > COPY_TIME_BUDGET_MS;

// Troca de marcadores em UMA passada: o que entra (perfil, cartao, mensagens) nunca e relido como marcador. Marcador
// sem valor (ex.: {{nome}}, que o redator tem de ESCREVER) fica como esta.
export function preencher(prompt: string, vals: Record<string, string>): string {
  return prompt.replace(/\{\{(\w+)\}\}/g, (m, k: string) => (Object.prototype.hasOwnProperty.call(vals, k) ? vals[k] : m));
}

// ---------------------------------------------------------------- a regra de formato (espelho de ob_cx_copy_formato)
// MESMA ordem e MESMOS motivos da funcao do banco (025a). O tamanho e String.length - o que o gen-li-copy corta -, e
// bate com o char_length do banco porque todo caractere acima de U+FFFF ja foi recusado como emoji antes.
// Review m1 (025d/025e): invisiveis (U+200B-200C, 200E-200F, 202A-202E, 2060-2064, FEFF) e o emoji de apresentacao padrao do
// plano basico. O ZWJ (U+200D) fica na classe de EMOJI: e o que junta emoji composto, e o dono le "emoji", nao "caractere".
export function formatoCopy(t: string, limite: number): string | null {
  if (typeof t !== "string" || t.replace(/[ \t\r\n]/g, "") === "") return "mensagem_vazia";
  if (/[\u{1}-\u{8}\u{B}\u{C}\u{E}-\u{1F}\u{7F}\u{200B}-\u{200C}\u{200E}-\u{200F}\u{202A}-\u{202E}\u{2060}-\u{2064}\u{FEFF}]/u.test(t)) return "caractere_invalido";
  if (/[\u{10000}-\u{10FFFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE00}-\u{FE0F}\u{200D}\u{20E3}\u{231A}-\u{231B}\u{23E9}-\u{23F3}\u{23F8}-\u{23FA}\u{25AA}-\u{25AB}\u{25B6}\u{25C0}\u{25FB}-\u{25FE}]/u.test(t)) return "emoji";
  if (t.length > limite) return "mensagem_longa";
  if (/[{}]/.test(t) || /\[[^\]\n]{1,40}\]/.test(t)) return "placeholder";
  if (/(^|[ \t\r\n(])#[^ \t\r\n#.,;:!?)]/.test(t)) return "hashtag";
  if (/^[=+@\t\r-]/.test(t)) return "comeca_com_simbolo";
  return null;
}

// ---------------------------------------------------------------- o que so vale para texto da IA
const ESTRANHO = [
  "prazer em te conhecer", "prazer em conhecer", "muito prazer", "vi seu perfil", "vi o seu perfil", "encontrei seu perfil",
  "encontrei o seu perfil", "me deparei com seu perfil", "me apresentar", "meu nome e", "obrigado por aceitar", "obrigada por aceitar",
  "obrigado por me aceitar", "obrigada por me aceitar", "obrigado pela conexao", "obrigada pela conexao", "obrigado por conectar",
  "nice to meet you", "pleasure to meet", "came across your profile", "saw your profile", "introduce myself", "my name is",
  "thanks for accepting", "thank you for accepting", "thanks for connecting", "thank you for connecting",
].map(norm);
const HISTORIA = [
  "como conversamos", "como a gente conversou", "como combinamos", "da ultima vez que", "quando trabalhamos juntos",
  "lembra quando", "lembra de quando", "nossa ultima conversa", "as we discussed", "as we talked", "last time we",
  "when we worked together", "our last conversation",
].map(norm);
const STOP_PT = new Set(["de", "que", "nao", "para", "com", "uma", "um", "voce", "voces", "o", "os", "as", "e", "em", "se", "mas", "como",
  "mais", "por", "seu", "sua", "isso", "esse", "essa", "tudo", "bem", "aqui", "ai", "faz", "sentido", "gente", "conversa", "da", "do", "na", "no"]);
const STOP_EN = new Set(["the", "and", "you", "to", "of", "is", "your", "for", "with", "that", "it", "on", "are", "be", "this", "we",
  "would", "if", "how", "what", "have", "could", "chat", "quick", "about", "there", "hope", "were"]);

// Idioma pelo peso das palavras funcionais (so com 6+ palavras); o juiz confere de novo.
export function idiomaCerto(t: string, idioma: string): boolean {
  const ws = norm(t).split(" ").filter(Boolean);
  if (ws.length < 6) return true;
  const pt = ws.filter((w) => STOP_PT.has(w)).length;
  const en = ws.filter((w) => STOP_EN.has(w)).length;
  return idioma === "en-US" ? en >= 2 && en >= pt : pt >= 2 && pt >= en;
}

const MESES_EN = "january february march april may june july august september october november december";
// "uns 15 minutos" nao e fato da pessoa: numero seguido de unidade de tempo sai antes da conferencia de lastro.
const TEMPO = /\b\d{1,3}\s*(min|mins|minuto|minutos|minute|minutes|h|hora|horas|hour|hours|dia|dias|day|days|semana|semanas|week|weeks)\b/giu;
const PRONOMES_EN = new Set(["i", "i'm", "i've", "i'd", "i'll", "i’m", "i’ve", "i’d", "i’ll"]);

// Termo proprio sem lastro numa MENSAGEM: maiuscula fora do inicio de frase, sigla ou numero que nao estao no corpus
// permitido (pessoa + oferta + meses). O inicio de cada frase so e conferido se for sigla ou numero (mensagem comeca
// toda frase com maiuscula); o resto fica com o juiz.
export function termosCopySemLastro(texto: string, corpus: string): string[] {
  const fora: string[] = [];
  const frases = texto.replace(TEMPO, " ").split(/(?<=[.!?\u{2026}:])\s+|\n+/u);
  for (const f of frases) {
    const toks = f.split(/\s+/).map((t) => t.replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, "")).filter(Boolean);
    toks.forEach((t, i) => {
      if (PRONOMES_EN.has(t.toLowerCase())) return;
      const sigla = /^[\p{Lu}\p{N}]{2,}$/u.test(t) && /\p{Lu}/u.test(t);
      const maiuscula = /\p{Lu}/u.test(t) && i > 0;
      if (!(/\p{N}/u.test(t) || sigla || maiuscula)) return;
      const n = norm(t);
      if (n && !n.split(" ").every((w) => contem(corpus, w))) fora.push(t);
    });
  }
  return fora;
}

export type CtxCopy = {
  pessoa: Pessoa; oferta: unknown; universo: string[]; toques: number; limite: number; idioma: string;
  nome: string | null; conectados_desde: string | null;
};
export type VereditoCopy =
  | { resultado: "ok"; textos: string[]; finais: string[] }
  | { resultado: "reprovado" | "sem_saida_util"; motivo: string; toque?: number };

// O nome que entra no lugar de {{nome}}: a 1a palavra do first_name, so letras (e ' -). Fora disso, "sem nome".
export function limparNome(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const n = v.trim().split(/\s+/)[0] ?? "";
  return /^\p{L}[\p{L}'\u{2019}-]{0,29}$/u.test(n) ? n : null;
}

// Link numa mensagem (review M3). Esquema ou "www." sempre e link; dominio solto (inclusive encurtador: bit.ly, lnkd.in)
// tambem - SALVO quando o token, sem caminho, esta no texto da propria pessoa: "ASP.NET"/"VB.NET" nas competencias e
// lastro, nao endereco. O site da empresa NAO conta como lastro (e endereco de verdade).
const DOMINIO = /[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)*\.(?:com\.br|com|net|org|io|dev|ai|app|ly|in|me|co|to|gl)(?![\p{L}\p{N}-])(\/\S*)?/giu;
export function temLink(t: string, pessoa: Pessoa): boolean {
  if (/https?:\/\/|www\./i.test(t)) return true;
  const emp = pessoa?.empresa && typeof pessoa.empresa === "object" ? { ...pessoa.empresa, site: null } : pessoa?.empresa;
  const lastro = textos({ ...pessoa, empresa: emp }).join(" | ").toLowerCase();
  for (const m of t.matchAll(DOMINIO)) {
    if (m[1] || !lastro.includes(m[0].toLowerCase())) return true;
  }
  return false;
}

export function barreiraCopy(bruto: string, ctx: CtxCopy): VereditoCopy {
  const limpo = bruto.trim().replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "");
  if (!limpo) return { resultado: "sem_saida_util", motivo: "resposta_vazia" };
  let o: unknown;
  try { o = JSON.parse(limpo); } catch { return { resultado: "sem_saida_util", motivo: "json_invalido" }; }
  const ms = (o as { mensagens?: unknown })?.mensagens;
  if (!o || typeof o !== "object" || !Array.isArray(ms)) return { resultado: "sem_saida_util", motivo: "formato_inesperado" };
  if (ms.length !== ctx.toques) return { resultado: "reprovado", motivo: "toques_errados" };
  const brutos: string[] = [];
  for (let i = 0; i < ms.length; i++) {
    const m = ms[i] as { toque?: unknown; texto?: unknown };
    if (m?.toque !== i + 1 || typeof m?.texto !== "string") return { resultado: "reprovado", motivo: "toques_errados" };
    brutos.push(m.texto);
  }

  // v8: o lastro da pessoa (do site, os trechos - nunca o fato do gancho) e, da OFERTA, so name + resolve (M2 do review da 1.0);
  // v9: o da COPY (paraCopy - sem URL, sem a aderencia; m5: a empresa so pelos trechos de setor/vende/publico e dos ganchos)
  const corpusPessoa = expandir(norm(textos(paraCopy(ctx.pessoa)).join(" | ")));
  const corpus = `${corpusPessoa} ${norm(textos(ofertaLastro(ctx.oferta)).join(" | "))} ${norm(ctx.conectados_desde ?? "")} ${SEMPRE} ${MESES_EN}`;
  const finais: string[] = [];
  for (let i = 0; i < brutos.length; i++) {
    const t = brutos[i];
    const toque = i + 1;
    if (t.includes("{{nome}}") && !ctx.nome) return { resultado: "reprovado", motivo: "nome_sem_dado", toque };
    const fim = t.split("{{nome}}").join(ctx.nome ?? "");
    const f = formatoCopy(fim, ctx.limite);
    if (f) return { resultado: "reprovado", motivo: f, toque };
    if (/\r/.test(fim)) return { resultado: "reprovado", motivo: "formato_invalido", toque };
    if (temLink(fim, ctx.pessoa)) return { resultado: "reprovado", motivo: "link", toque };
    if (/^\s*([-*\u{2022}\u{00B7}\u{25AA}\u{25BA}]|\d{1,2}[.)])\s/mu.test(fim)) return { resultado: "reprovado", motivo: "folheto", toque };
    const n = ` ${norm(fim)} `;
    if (ESTRANHO.some((x) => n.includes(` ${x} `))) return { resultado: "reprovado", motivo: "trata_como_estranho", toque };
    if (HISTORIA.some((x) => n.includes(` ${x} `))) return { resultado: "reprovado", motivo: "historia_inventada", toque };
    if (!idiomaCerto(fim, ctx.idioma)) return { resultado: "reprovado", motivo: "idioma_trocado", toque };
    if (CODIGO.test(fim)) return { resultado: "reprovado", motivo: "codigo_na_frase", toque };
    if (fatoDatado(fim)) return { resultado: "reprovado", motivo: "fato_datado", toque };
    const semNome = t.split("{{nome}}").join(" ");
    if (termosCopySemLastro(semNome, corpus).length > 0) return { resultado: "reprovado", motivo: "termo_sem_lastro", toque };
    if (empresaDeOutro(semNome, corpusPessoa, ctx.universo)) return { resultado: "reprovado", motivo: "empresa_de_outro_perfil", toque };
    finais.push(fim);
  }
  return { resultado: "ok", textos: brutos, finais };
}

export function esquemaCopy() {
  return {
    type: "json_schema",
    json_schema: {
      name: "mensagens_da_conexao",
      strict: true,
      schema: {
        type: "object",
        properties: {
          mensagens: {
            type: "array",
            items: {
              type: "object",
              properties: { toque: { type: "integer" }, texto: { type: "string" } },
              required: ["toque", "texto"],
              additionalProperties: false,
            },
          },
        },
        required: ["mensagens"],
        additionalProperties: false,
      },
    },
  };
}

export function esquemaCopyJuiz() {
  return {
    type: "json_schema",
    json_schema: {
      name: "conferencia_das_mensagens",
      strict: true,
      schema: {
        type: "object",
        properties: {
          sem_lastro: { type: "array", items: { type: "string" } },
          // v9 (M2 do review da 6.0): cada afirmacao sobre a EMPRESA com o UM trecho que a sustenta - a edge confere o trecho
          afirmacoes_empresa: { type: "array", items: { type: "object", properties: { afirmacao: { type: "string" }, trecho: { type: "string" } },
                                                        required: ["afirmacao", "trecho"], additionalProperties: false } },
          trata_como_estranho: { type: "boolean" },
          historia_inventada: { type: "boolean" },
          folheto: { type: "boolean" },
          idioma_certo: { type: "boolean" },
        },
        required: ["sem_lastro", "afirmacoes_empresa", "trata_como_estranho", "historia_inventada", "folheto", "idioma_certo"],
        additionalProperties: false,
      },
    },
  };
}

// O veredito do juiz do copy: null se ilegivel; o MOTIVO da reprovacao, ou "" se passou. O texto da lista nunca sai.
// v9: `trechos` = os da empresa que a copy viu (trechosDaEmpresa); cada afirmacao sobre a empresa tem de citar UM deles (ou um
// pedaco de 3+ palavras dele): trecho vazio, inventado ou costurado de dois = juiz_trecho_sem_lastro.
export function lerJuizCopy(bruto: string, trechos: string[] = []): string | null {
  const limpo = bruto.trim().replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "");
  let o: Record<string, unknown>;
  try { o = JSON.parse(limpo); } catch { return null; }
  if (!o || typeof o !== "object" || !Array.isArray(o.sem_lastro) || !Array.isArray(o.afirmacoes_empresa)
      || typeof o.trata_como_estranho !== "boolean" || typeof o.historia_inventada !== "boolean"
      || typeof o.folheto !== "boolean" || typeof o.idioma_certo !== "boolean") return null;
  if ((o.sem_lastro as unknown[]).some((x) => typeof x === "string" && x.trim() !== "")) return "juiz_sem_lastro";
  const ts = trechos.map(norm);
  for (const a of o.afirmacoes_empresa as unknown[]) {
    const t = norm((a as Pessoa | null)?.trecho);
    if (!t || !ts.some((x) => contem(x, t) && (t === x || t.split(" ").length >= 3))) return "juiz_trecho_sem_lastro";
  }
  if (o.trata_como_estranho) return "juiz_trata_como_estranho";
  if (o.historia_inventada) return "juiz_historia_inventada";
  if (o.folheto) return "juiz_folheto";
  if (!o.idioma_certo) return "juiz_idioma";
  return "";
}

async function escreverUm(c: Ctx, conf: Cfg, juiz: Cfg, base: Omit<CtxCopy, "pessoa" | "nome" | "conectados_desde">,
                          item: Record<string, unknown>): Promise<Saida> {
  const id = item.item_id;
  // v9 (M2 do review da 6.0): redator, barreira e juiz veem a MESMA pessoa - paraCopy: so o trecho (o redator copiava o "fato"),
  // sem URL; na 3a tentativa (2 reprovacoes pagas), sem os ganchos
  const ctx: CtxCopy = { ...base, pessoa: paraCopy((item.pessoa ?? {}) as Pessoa, Number(item.tentativas ?? 0) >= 2), nome: limparNome(item.primeiro_nome),
                         conectados_desde: typeof item.conectados_desde === "string" ? item.conectados_desde : null };
  const pedido = preencher(conf.prompt, {
    voz: JSON.stringify(item.__voz ?? {}, null, 1), oferta: JSON.stringify(ctx.oferta, null, 1),
    pessoa: JSON.stringify(ctx.pessoa, null, 1), conectados_desde: ctx.conectados_desde ?? "", idioma: ctx.idioma,
    toques: String(ctx.toques), limite: String(ctx.limite),
    tem_nome: ctx.nome ? "disponível (use {{nome}} para chamar a pessoa pelo nome)" : "sem nome",
  });
  const ch = await chamar(c.key, conf, pedido, esquemaCopy(), COPY_MAX_TOKENS, COPY_TIMEOUT_MS, { sb: c.sb, ref: id });
  if (ch.kind === "erro") {
    if (ch.motivo === "moderacao") {
      return { r: { item_id: id, resultado: "reprovado", motivo: "moderacao", model: conf.model, tokens_in: null, tokens_out: null, cost_usd: 0, custo_estimado: false }, erro: null };
    }
    if (ch.pago) {
      return { r: { item_id: id, resultado: "sem_saida_util", motivo: "sem_resposta_paga", model: conf.model, tokens_in: null, tokens_out: null, cost_usd: ch.custo, custo_estimado: true }, erro: null };
    }
    return { r: { item_id: id, resultado: "liberado" }, erro: ch.motivo, detalhe: { http: ch.http ?? null, mensagem_do_provedor: ch.mensagem || null, modelo: conf.model } };
  }
  const b0 = { item_id: id, model: ch.model, tokens_in: ch.tokens_in, tokens_out: ch.tokens_out, cost_usd: ch.cost, custo_estimado: ch.estimado };
  if (ch.cortada) return { r: { ...b0, resultado: "sem_saida_util", motivo: "saida_cortada" }, erro: "saida_cortada", detalhe: { tokens_saida: ch.tokens_out, limite: COPY_MAX_TOKENS, modelo: conf.model } };
  const v = barreiraCopy(ch.conteudo, ctx);
  if (v.resultado !== "ok") return { r: { ...b0, resultado: v.resultado, motivo: v.motivo }, erro: null };

  // O JUIZ, com {{nome}} ainda no lugar (o nome nao vai a modelo nenhum). Ele confere contra o LASTRO - a pessoa da copy e a
  // oferta so com name + resolve (o redator recebe a oferta inteira como regua)
  const pj = preencher(juiz.prompt, {
    pessoa: JSON.stringify(ctx.pessoa, null, 1), oferta: JSON.stringify(ofertaLastro(ctx.oferta), null, 1), idioma: ctx.idioma,
    mensagens: JSON.stringify(v.textos.map((texto, i) => ({ toque: i + 1, texto })), null, 1),
  });
  const jz = await chamar(c.key, juiz, pj, esquemaCopyJuiz(), COPY_JUIZ_MAX_TOKENS, JUIZ_TIMEOUT_MS, { sb: c.sb, ref: id });
  if (jz.kind === "erro") {
    const extra = jz.pago ? (jz.custo ?? 0) : 0;
    // review M1: 403 de moderacao do juiz e do TEXTO desta pessoa (como no redator) - reprovacao contada, nao laco pago
    if (jz.motivo === "moderacao") {
      return { r: { ...b0, cost_usd: ch.cost + extra, custo_estimado: ch.estimado || !!jz.pago, resultado: "reprovado", motivo: "moderacao" }, erro: null };
    }
    return {
      r: { ...b0, cost_usd: ch.cost + extra, custo_estimado: ch.estimado || !!jz.pago, resultado: "sem_saida_util", motivo: "juiz_indisponivel" },
      erro: PARA_TUDO.has(jz.motivo) ? jz.motivo : null,
      detalhe: { passo: "juiz", http: jz.http ?? null, mensagem_do_provedor: jz.mensagem || null, modelo: juiz.model },
    };
  }
  const tot = { ...b0, cost_usd: ch.cost + jz.cost, tokens_in: soma(ch.tokens_in, jz.tokens_in), tokens_out: soma(ch.tokens_out, jz.tokens_out), custo_estimado: ch.estimado || jz.estimado };
  // review M1: juiz CORTADO e configuracao (o raciocinio comeu o max_tokens): para tudo, sem contar para a pessoa
  if (jz.cortada) {
    return { r: { ...tot, resultado: "sem_saida_util", motivo: "saida_cortada" }, erro: "saida_cortada",
             detalhe: { passo: "juiz", tokens_saida: jz.tokens_out, limite: COPY_JUIZ_MAX_TOKENS, modelo: juiz.model } };
  }
  // ilegivel: juiz_indisponivel, com teto proprio no banco (3 -> ia_indisponivel/copy_juiz) e a reserva recuada
  const veredito = lerJuizCopy(jz.conteudo, trechosDaEmpresa(ctx.pessoa));
  if (veredito === null) return { r: { ...tot, resultado: "sem_saida_util", motivo: "juiz_indisponivel" }, erro: null };
  if (veredito !== "") return { r: { ...tot, resultado: "reprovado", motivo: veredito }, erro: null };
  const copy: Record<string, string> = {};
  v.finais.forEach((t, i) => { copy[`t${i + 1}`] = t; });
  return { r: { ...tot, resultado: "ok", copy }, erro: null };
}

// ---------------------------------------------------------------- copy
async function acaoCopy(c: Ctx, roundId: string, dryRun: boolean, limite: number, params: { toques: number; limite: number } | null): Promise<Response> {
  const A = "copy";
  const tot = { processados: 0, escritos: 0, reprovados: 0, sem_saida_util: 0, liberados: 0, esgotados: 0, recusados_no_banco: 0, chamadas: 0, usd: 0 };
  const motivos: Record<string, number> = {};
  const somar = (a: Record<string, unknown>) => {
    tot.escritos += Number(a.escritos ?? 0); tot.reprovados += Number(a.reprovados ?? 0);
    tot.sem_saida_util += Number(a.sem_saida_util ?? 0); tot.liberados += Number(a.liberados ?? 0);
    tot.esgotados += Number(a.esgotados ?? 0); tot.recusados_no_banco += Number(a.recusados_no_banco ?? 0);
    tot.chamadas += Number(a.chamadas_pagas ?? 0); tot.usd += Number(a.custo_usd ?? 0);
    for (const [k, n] of Object.entries((a.motivos ?? {}) as Record<string, number>)) motivos[k] = (motivos[k] ?? 0) + Number(n);
  };
  const resumo = () => ({
    processados: tot.processados, escritos: tot.escritos, reprovados: tot.reprovados, sem_saida_util: tot.sem_saida_util,
    liberados: tot.liberados, esgotados: tot.esgotados, recusados_no_banco: tot.recusados_no_banco,
    custo: { chamadas: tot.chamadas, usd: Math.round(tot.usd * 10000) / 10000 }, motivos,
  });

  if (dryRun) {
    if (params) {
      const st = await rpc(c, "ob_cx_copy_start", { p_round_id: roundId, p_toques: params.toques, p_char_limit: params.limite, p_actor: ACTOR, p_dry_run: true });
      if (st.falha) return falhar(roundId, st.falha, {}, A);
    }
    const s = await rpc(c, "ob_cx_copy_claim", { p_round_id: roundId, p_limit: 1, p_actor: ACTOR, p_dry_run: true });
    if (s.falha) return falhar(roundId, s.falha, {}, A);
    const d = s.data!;
    const hist = (d.historico ?? {}) as Record<string, unknown>;
    const medio = typeof hist.custo_medio_usd === "number" ? hist.custo_medio_usd : null;
    const n = Number(d.a_escrever ?? 0);
    return j({
      ok: true, action: A, round_id: roundId, dry_run: true, fase: d.fase, processados: 0, restantes: n, em_voo: d.em_voo,
      toques: d.toques ?? params?.toques ?? null, limite_caracteres: d.limite_caracteres ?? params?.limite ?? null, reinvocar: false,
      custo: { chamadas: 0, usd: 0, projetado_usd: Math.round(n * (medio ?? COPY_ESTIMATIVA_USD) * 1.3 * 10000) / 10000,
               base_da_projecao: medio === null ? `estimativa de partida (US$ ${COPY_ESTIMATIVA_USD} por pessoa), +30% de tentativas` : `media de ${hist.chamadas} chamadas pagas, +30% de tentativas` },
      ms: c.now() - c.t0,
    });
  }

  if (!Deno.env.get("OPENROUTER_API_KEY")) registrarChamadaIA(c.sb, ACTOR, null, null, registroSemChamadaIA("secret_ausente"), null, null);
  const key = Deno.env.get("OPENROUTER_API_KEY");
  if (!key) return falhar(roundId, { motivo: "secret_ausente", detalhe: { segredo: "OPENROUTER_API_KEY" } }, {}, A);
  c.key = key;
  const pr = await lerPromptsDe(c, [["copy", ["{{voz}}", "{{oferta}}", "{{pessoa}}", "{{idioma}}", "{{toques}}", "{{limite}}", "{{tem_nome}}"]],
                                    ["copy_juiz", ["{{pessoa}}", "{{oferta}}", "{{idioma}}", "{{mensagens}}"]]]);
  if ("falha" in pr) return falhar(roundId, pr.falha, {}, A);
  const [conf, juiz] = pr.cfgs;
  if (params) {
    const st = await rpc(c, "ob_cx_copy_start", { p_round_id: roundId, p_toques: params.toques, p_char_limit: params.limite, p_actor: ACTOR, p_dry_run: false });
    if (st.falha) return falhar(roundId, st.falha, {}, A);
  }
  const u = await rpc(c, "ob_cx_score_universo", { p_round_id: roundId });
  if (u.falha) return falhar(roundId, u.falha, {}, A);
  const universo = (Array.isArray(u.data) ? u.data : []) as string[];

  let restantes: unknown = null;
  let emVoo: unknown = null;
  let fase: unknown = null;
  let parou: Falha | null = null;
  let rodou = false;
  let concluiu = false;
  while (tot.processados < limite && !semTempoCopy(c)) {
    rodou = true;
    const cl = await rpc(c, "ob_cx_copy_claim", { p_round_id: roundId, p_limit: Math.min(COPY_LOTE, limite - tot.processados), p_actor: ACTOR, p_dry_run: false });
    if (cl.falha) { parou = cl.falha; break; }
    fase = cl.data!.fase;
    restantes = cl.data!.a_escrever;
    emVoo = cl.data!.em_voo;
    const itens = (cl.data!.itens ?? []) as Record<string, unknown>[];
    if (itens.length === 0) break;
    const base = { oferta: cl.data!.oferta, universo, toques: Number(cl.data!.toques), limite: Number(cl.data!.limite_caracteres), idioma: String(cl.data!.idioma) };
    const saidas = await Promise.all(itens.map((it) => escreverUm(c, conf, juiz, base, { ...it, __voz: cl.data!.voz })));
    const nCort = saidas.filter((s) => s.erro === "saida_cortada").length;
    if (nCort > 0 && nCort * 2 < itens.length) {
      for (const s of saidas) if (s.erro === "saida_cortada") { s.r.motivo = "resposta_longa_demais"; s.erro = null; }
    }
    const prompts = { copy: conf.id, copy_juiz: juiz.id };
    const args = { p_round_id: roundId, p_claim_id: cl.data!.claim_id, p_results: saidas.map((s) => ({ ...s.r, prompts })), p_actor: ACTOR, p_dry_run: false };
    let ap = await rpc(c, "ob_cx_copy_apply", args);
    if (ap.falha) ap = await rpc(c, "ob_cx_copy_apply", args);
    if (ap.falha) {
      const pagas = saidas.map((s) => s.r).filter((r) => r.resultado !== "liberado");
      const regs = await Promise.all(pagas.map((r) => rpc(c, "ob_cx_ai_cost_record", {
        p_round_id: roundId, p_purpose: "copy", p_model: r.model, p_tokens_in: r.tokens_in, p_tokens_out: r.tokens_out,
        p_cost_usd: r.cost_usd, p_actor: ACTOR, p_dry_run: false,
      })));
      const usd = (f: (i: number) => boolean) => Math.round(pagas.reduce((acc: number, r, i) => acc + (f(i) ? Number(r.cost_usd) : 0), 0) * 1e6) / 1e6;
      parou = { motivo: ap.falha.motivo, detalhe: { ...(ap.falha.detalhe ?? {}), passo: "apply",
        custo_registrado_fora_do_lote_usd: usd((i) => !regs[i].falha), custo_nao_registrado_usd: usd((i) => !!regs[i].falha) } };
      break;
    }
    somar(ap.data!);
    tot.processados += itens.length;
    restantes = ap.data!.restantes;
    emVoo = ap.data!.em_voo;
    concluiu = concluiu || ap.data!.concluiu === true;

    const erros = saidas.map((s) => s.erro).filter((e): e is string => e !== null);
    const fatal = saidas.find((s) => s.erro !== null && PARA_TUDO.has(s.erro));
    if (fatal) { parou = { motivo: fatal.erro!, detalhe: fatal.detalhe }; break; }
    if (erros.length === itens.length) { parou = { motivo: erros[0], detalhe: saidas[0].detalhe }; break; }
    const ssu = saidas.map((s) => s.r).filter((r) => r.resultado === "sem_saida_util");
    if (itens.length >= LOTE_MIN_PARADA && ssu.length === itens.length) {
      parou = { motivo: "sem_saida_util_em_lote", detalhe: { motivo: ssu[0].motivo, lote: itens.length } };
      break;
    }
  }

  if (parou) {
    const passageiro = FALHAS[parou.motivo]?.natureza === "transitorio"
      || (parou.motivo === "sem_saida_util_em_lote" && ["sem_resposta_paga", "juiz_indisponivel"].includes(String(parou.detalhe?.motivo)));
    return falhar(roundId, parou, { ...resumo(), dry_run: false, restantes, em_voo: emVoo, reinvocar: passageiro, concluiu }, A);
  }
  return j({
    ok: true, action: A, round_id: roundId, dry_run: false, fase, ...resumo(),
    modelo: { redator: conf.model, juiz: juiz.model }, prompts: { redator: conf.id, juiz: juiz.id }, restantes, em_voo: emVoo,
    reinvocar: !rodou || Number(restantes ?? 0) > 0, concluiu, ms: c.now() - c.t0,
  });
}

// Prompts + capacidades de cada modelo (uma consulta por modelo), ANTES de reservar ou ler qualquer coisa.
async function lerPromptsDe(c: Ctx, lista: [string, string[]][]): Promise<{ cfgs: Cfg[] } | { falha: Falha }> {
  const cfgs: Cfg[] = [];
  for (const [uso, marcas] of lista) {
    const p = await lerUmPrompt(c, uso, marcas);
    if (p.falha) return { falha: p.falha };
    cfgs.push(p.cfg!);
  }
  const vistas = new Map<string, Awaited<ReturnType<typeof capacidades>>>();
  for (const cfg of cfgs) {
    if (!vistas.has(cfg.model)) vistas.set(cfg.model, await capacidades(cfg.model));
    const cap = vistas.get(cfg.model)!;
    if ("falha" in cap) return { falha: cap.falha };
    if (!cap.temperatura) cfg.temperature = null;
    cfg.raciocinio = cap.raciocinio;
    cfg.preco = cap.preco;
  }
  return { cfgs };
}

// ---------------------------------------------------------------- voz: o cartao
export function esquemaVoz() {
  const lista = { type: "array", items: { type: "string" } };
  return {
    type: "json_schema",
    json_schema: {
      name: "cartao_de_voz",
      strict: true,
      schema: {
        type: "object",
        properties: {
          tom: { type: "string" }, tratamento: { type: "string" }, abertura: { type: "string" }, fechamento: { type: "string" },
          tamanho: { type: "string" }, vocabulario: lista, evita: lista, exemplos_de_frase: lista,
        },
        required: [...CARTAO_CHAVES],
        additionalProperties: false,
      },
    },
  };
}

// O cartao que o modelo devolveu, ou o motivo da reprovacao. Nada daqui vai para log.
export function barreiraVoz(bruto: string): { ok: true; cartao: Record<string, unknown> } | { ok: false; motivo: string } {
  const limpo = bruto.trim().replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "");
  if (!limpo) return { ok: false, motivo: "resposta_vazia" };
  let o: Record<string, unknown>;
  try { o = JSON.parse(limpo); } catch { return { ok: false, motivo: "json_invalido" }; }
  if (!o || typeof o !== "object" || Array.isArray(o)) return { ok: false, motivo: "formato_inesperado" };
  const ks = Object.keys(o);
  if (ks.length !== CARTAO_CHAVES.length || !CARTAO_CHAVES.every((k) => ks.includes(k))) return { ok: false, motivo: "campos_faltando" };
  const todos: string[] = [];
  for (const k of ["tom", "tratamento", "abertura", "fechamento", "tamanho"]) {
    const v = o[k];
    if (typeof v !== "string" || v.trim() === "" || v.length > 300) return { ok: false, motivo: "campo_invalido" };
    todos.push(v);
  }
  for (const [k, max, tam] of [["vocabulario", 8, 80], ["evita", 8, 120], ["exemplos_de_frase", 5, 120]] as [string, number, number][]) {
    const v = o[k];
    if (!Array.isArray(v) || v.length > max || v.some((x) => typeof x !== "string" || x.trim() === "" || x.length > tam)) {
      return { ok: false, motivo: "lista_invalida" };
    }
    todos.push(...(v as string[]));
  }
  for (const t of todos) {
    if (/[\u{10000}-\u{10FFFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE00}-\u{FE0F}\u{200D}]/u.test(t)) return { ok: false, motivo: "emoji" };
    if (/https?:\/\/|www\./i.test(t)) return { ok: false, motivo: "link" };
    if (/[{}\[\]]/.test(t) || /(^|\s)#[^\s#]/.test(t)) return { ok: false, motivo: "placeholder_ou_hashtag" };
  }
  const cartao: Record<string, unknown> = {};
  for (const k of CARTAO_CHAVES) cartao[k] = o[k];
  // o CHECK do banco e de 4.096 caracteres no texto do jsonb (que poe espaco depois de ":" e ","): folga aqui
  if (JSON.stringify(cartao).length > 3500) return { ok: false, motivo: "cartao_longo" };
  return { ok: true, cartao };
}

type Post = { texto: string };
// Os posts da propria conta: so texto proprio (sem repost, sem post de outro autor), cortado, no maximo POSTS_USADOS.
export function postsProprios(items: unknown[], providerId: string): { usados: Post[]; repost_ou_outro: number; vazios: number } {
  let repost = 0;
  let vazios = 0;
  const usados: Post[] = [];
  for (const it of items) {
    const p = (it ?? {}) as Record<string, unknown>;
    const autor = (p.author as Record<string, unknown> | undefined)?.id;
    if (p.is_repost === true || (typeof autor === "string" && autor !== "" && autor !== providerId)) { repost++; continue; }
    const t = typeof p.text === "string" ? p.text.trim() : "";
    if (!t) { vazios++; continue; }
    if (usados.length < POSTS_USADOS) usados.push({ texto: t.slice(0, POST_MAX_CHARS) });
  }
  return { usados, repost_ou_outro: repost, vazios };
}

export function classifyUnipile(status: number): string {
  if (status === 401) return "unipile_chave_recusada";
  if (status === 403 || status === 422) return "conta_recusada_pela_unipile";
  if (status === 404) return "perfil_proprio_nao_encontrado";
  if (status === 429) return "unipile_http_429";
  if (status >= 500) return "unipile_http_5xx";
  return "resposta_inesperada_unipile";
}

// UMA leitura: a pagina de posts da propria conta. Nunca a sessao de outra pessoa, nunca post de conexao (RF-09).
async function lerPostsProprios(conta: string, providerId: string): Promise<{ items: unknown[] } | { falha: Falha }> {
  let d = (Deno.env.get("UNIPILE_DSN") ?? "").trim().replace(/\/+$/, "");
  if (d && !/^https?:\/\//i.test(d)) d = "https://" + d;
  const key = Deno.env.get("UNIPILE_API_KEY");
  if (!d) return { falha: { motivo: "secret_ausente", detalhe: { segredo: "UNIPILE_DSN" } } };
  if (!key) return { falha: { motivo: "secret_ausente", detalhe: { segredo: "UNIPILE_API_KEY" } } };
  const u = new URL(`${d}/api/v1/users/${encodeURIComponent(providerId)}/posts`);
  u.searchParams.set("account_id", conta);
  u.searchParams.set("limit", String(POSTS_PEDIDOS));
  let r: Response;
  let t: string;
  try {
    r = await fetch(u.toString(), { headers: { "X-API-KEY": key, accept: "application/json" }, signal: AbortSignal.timeout(UNIPILE_TIMEOUT_MS) });
    t = await r.text();
  } catch (e) {
    const name = (e as { name?: string })?.name ?? "";
    return { falha: { motivo: name === "TimeoutError" || name === "AbortError" ? "unipile_sem_resposta" : "falha_de_rede_unipile" } };
  }
  let body: Record<string, unknown> | null = null;
  try { body = t ? JSON.parse(t) : null; } catch { body = null; }
  if (!r.ok) {
    // so o TIPO do erro da Unipile (ex.: errors/disconnected_account), nunca o corpo
    const tipo = typeof body?.type === "string" ? String(body.type).slice(0, 80) : null;
    return { falha: { motivo: classifyUnipile(r.status), detalhe: { http: r.status, tipo } } };
  }
  const items = body?.items;
  if (!Array.isArray(items)) return { falha: { motivo: "resposta_inesperada_unipile", detalhe: { http: r.status } } };
  return { items };
}

async function acaoVoz(c: Ctx, roundId: string, dryRun: boolean, exemplos: string[], refazer: boolean): Promise<Response> {
  const A = "voice";
  const rd = await c.sb.from("ob_cx_rounds").select("id, unipile_account_id, phase").eq("id", roundId).maybeSingle();
  if (rd.error) return falhar(roundId, rpcFailure(rd.error), {}, A);
  if (!rd.data) return falhar(roundId, { motivo: "rodada_inexistente" }, {}, A);
  if (["ativada", "abortada"].includes(String(rd.data.phase))) return falhar(roundId, { motivo: "fase_invalida", detalhe: { fase: rd.data.phase } }, {}, A);
  const conta = String(rd.data.unipile_account_id);

  const vs = await c.sb.from("ob_cx_voices").select("id, status, card, source, approved_at, approved_by, created_at")
    .eq("unipile_account_id", conta).in("status", ["aprovado", "rascunho"]);
  if (vs.error) return falhar(roundId, rpcFailure(vs.error), {}, A);
  const vozes = (vs.data ?? []) as Record<string, unknown>[];
  const aprovado = vozes.find((v) => v.status === "aprovado");
  const rascunho = vozes.find((v) => v.status === "rascunho");
  const devolver = (v: Record<string, unknown>, extra: Record<string, unknown> = {}) => j({
    ok: true, action: A, round_id: roundId, dry_run: dryRun, reuso: true, voice_id: v.id, status: v.status, cartao: v.card,
    origem: v.source, aprovado_em: v.approved_at ?? null, aprovado_por: v.approved_by ?? null, ...extra,
    custo: { chamadas: 0, usd: 0 }, ms: c.now() - c.t0,
  });
  // Aprovado uma vez e REUSADO (RF-23): nada e lido nem pago. Cartao novo so com refazer:true. Exemplos colados sem
  // refazer NAO entram no aprovado - e isso e dito (review m4a), para a skill perguntar se o dono quer refazer.
  if (aprovado && !refazer) {
    return devolver(aprovado, exemplos.length === 0 ? {} : {
      exemplos_ignorados: exemplos.length,
      aviso: "ja ha um cartao aprovado: os exemplos colados nao foram usados - para um cartao novo com eles, chamar com refazer:true (paga uma chamada e o dono aprova de novo)",
    });
  }
  if (rascunho && !refazer && exemplos.length === 0) return devolver(rascunho);

  if (dryRun) {
    return j({
      ok: true, action: A, round_id: roundId, dry_run: true, reuso: false, ja_aprovado: !!aprovado, rascunho_existente: !!rascunho,
      vai_ler: { posts_da_propria_conta: POSTS_PEDIDOS, leituras_da_conta: 1 }, exemplos: exemplos.length,
      custo: { chamadas: 0, usd: 0, projetado_usd: VOZ_ESTIMATIVA_USD, base_da_projecao: "estimativa de partida (uma chamada)" },
      ms: c.now() - c.t0,
    });
  }

  if (!Deno.env.get("OPENROUTER_API_KEY")) registrarChamadaIA(c.sb, ACTOR, null, null, registroSemChamadaIA("secret_ausente"), null, null);
  const key = Deno.env.get("OPENROUTER_API_KEY");
  if (!key) return falhar(roundId, { motivo: "secret_ausente", detalhe: { segredo: "OPENROUTER_API_KEY" } }, {}, A);
  c.key = key;
  const pr = await lerPromptsDe(c, [["voz", ["{{posts}}", "{{exemplos}}"]]]);
  if ("falha" in pr) return falhar(roundId, pr.falha, {}, A);
  const [conf] = pr.cfgs;

  const snd = await c.sb.from("li_senders").select("provider_id, active").eq("unipile_account_id", conta).maybeSingle();
  if (snd.error) return falhar(roundId, rpcFailure(snd.error), {}, A);
  if (!snd.data) return falhar(roundId, { motivo: "conta_inexistente" }, {}, A);
  const providerId = typeof snd.data.provider_id === "string" ? snd.data.provider_id.trim() : "";
  if (!providerId) return falhar(roundId, { motivo: "conta_sem_provider_id" }, {}, A);
  // o balde de LEITURA da conta (o mesmo de quem le perfil por ela): sem ficha, nao le
  const rs = await rpc(c, "ob_li_reserve_read", { p_account_id: conta });
  if (rs.falha) return falhar(roundId, rs.falha, {}, A);
  const reserva = String(rs.data);
  if (reserva !== "ok") {
    const motivo = reserva === "interval" ? "leitura_sem_cota" : reserva === "inactive" ? "conta_inativa" : "conta_inexistente";
    return falhar(roundId, { motivo, detalhe: { reserva } }, {}, A);
  }
  const lidos = await lerPostsProprios(conta, providerId);
  if ("falha" in lidos) return falhar(roundId, lidos.falha, {}, A);
  const pp = postsProprios(lidos.items, providerId);
  // sem post e sem exemplo, nao ha voz para descrever - e ela nunca e inventada
  if (pp.usados.length === 0 && exemplos.length === 0) {
    return falhar(roundId, { motivo: "sem_material_de_voz", detalhe: { posts_lidos: lidos.items.length, repost_ou_outro: pp.repost_ou_outro, vazios: pp.vazios } }, {}, A);
  }

  const pedido = preencher(conf.prompt, {
    posts: JSON.stringify(pp.usados.map((p) => p.texto), null, 1), exemplos: JSON.stringify(exemplos, null, 1),
  });
  const ch = await chamar(c.key, conf, pedido, esquemaVoz(), VOZ_MAX_TOKENS, VOZ_TIMEOUT_MS, { sb: c.sb, ref: null });
  if (ch.kind === "erro" && !ch.pago) {
    return falhar(roundId, { motivo: ch.motivo === "moderacao" ? "pedido_recusado" : ch.motivo, detalhe: { http: ch.http ?? null, mensagem_do_provedor: ch.mensagem || null, modelo: conf.model } }, {}, A);
  }
  // toda chamada PAGA e registrada antes de qualquer outra decisao (custo desconhecido nao e zero)
  const custo = ch.kind === "pago" ? ch.cost : (ch.custo ?? 0);
  const reg = await rpc(c, "ob_cx_ai_cost_record", {
    p_round_id: roundId, p_purpose: "voice", p_model: ch.kind === "pago" ? ch.model : conf.model,
    p_tokens_in: ch.kind === "pago" ? ch.tokens_in : null, p_tokens_out: ch.kind === "pago" ? ch.tokens_out : null,
    p_cost_usd: custo, p_actor: ACTOR, p_dry_run: false,
  });
  const custoResp = { chamadas: 1, usd: Math.round(custo * 10000) / 10000, registrado: !reg.falha };
  if (ch.kind === "erro") return falhar(roundId, { motivo: ch.motivo, detalhe: { pago: true, modelo: conf.model } }, { custo: custoResp }, A);
  if (ch.cortada) return falhar(roundId, { motivo: "saida_cortada", detalhe: { tokens_saida: ch.tokens_out, limite: VOZ_MAX_TOKENS, modelo: conf.model } }, { custo: custoResp }, A);
  if (reg.falha) return falhar(roundId, reg.falha, { custo: { ...custoResp, nao_registrado_usd: custoResp.usd } }, A);
  const v = barreiraVoz(ch.conteudo);
  if (!v.ok) return falhar(roundId, { motivo: "cartao_reprovado", detalhe: { motivo: v.motivo } }, { custo: custoResp }, A);

  const origem = {
    posts_lidos: lidos.items.length, posts_usados: pp.usados.length, repost_ou_outro_autor: pp.repost_ou_outro,
    posts_sem_texto: pp.vazios, exemplos_colados: exemplos.length, modelo: ch.model,
    ...(lidos.items.length === 0 ? { sem_post: "a conta nao tem post proprio: cartao so com os exemplos colados" } : {}),
  };
  const sv = await rpc(c, "ob_cx_voice_save", { p_round_id: roundId, p_card: v.cartao, p_source: origem, p_actor: ACTOR, p_dry_run: false });
  if (sv.falha) return falhar(roundId, sv.falha, { custo: custoResp }, A);
  return j({
    ok: true, action: A, round_id: roundId, dry_run: false, reuso: false, voice_id: sv.data!.voice_id, status: "rascunho",
    cartao: v.cartao, origem, custo: custoResp, aprovacao: "gesto humano: mostrar o cartao ao dono e, com o sim dele, ob_cx_voice_approve",
    ms: c.now() - c.t0,
  });
}

// ---------------------------------------------------------------- entrada
export async function handler(req: Request, now: () => number = Date.now): Promise<Response> {
  if (req.method !== "POST") return j({ ok: false, motivo: "metodo_invalido" }, 405);
  const t0 = now();

  // Falha fechada: nada de banco nem de OpenRouter antes do header.
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret) return falhar(null, { motivo: "secret_ausente", detalhe: { segredo: "LI_PUSH_SECRET" } });
  if (req.headers.get("x-li-secret") !== secret) return falhar(null, { motivo: "nao_autorizado" });

  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object" || Array.isArray(body)) return falhar(null, { motivo: "corpo_invalido" });
  const action = String(body.action ?? "");
  if (!["score", "voice", "copy"].includes(action)) return falhar(null, { motivo: "acao_invalida", detalhe: { acoes: ["score", "voice", "copy"] } });
  const roundId = typeof body.round_id === "string" ? body.round_id : "";
  if (!UUID_RE.test(roundId)) return falhar(null, { motivo: "round_id_invalido" }, {}, action);
  if (body.dry_run !== undefined && typeof body.dry_run !== "boolean") return falhar(roundId, { motivo: "dry_run_invalido" }, {}, action);
  const dryRun = body.dry_run !== false;
  const limite = body.limite === undefined || body.limite === null ? (action === "copy" ? COPY_LIMITE_PADRAO : LIMITE_PADRAO) : body.limite;
  if (!(Number.isInteger(limite) && limite >= 1 && limite <= 1000)) return falhar(roundId, { motivo: "limite_invalido" }, {}, action);
  // voice: exemplos colados pelo dono (texto dele, nunca de terceiro) e refazer
  let exemplos: string[] = [];
  if (action === "voice") {
    const ex = body.exemplos ?? [];
    if (!Array.isArray(ex) || ex.length > EXEMPLOS_MAX
        || ex.some((x: unknown) => typeof x !== "string" || x.trim() === "" || x.length > EXEMPLO_MAX_CHARS)
        || ex.reduce((a: number, x: string) => a + x.length, 0) > EXEMPLOS_TOTAL_MAX) {
      return falhar(roundId, { motivo: "exemplos_invalidos" }, {}, action);
    }
    exemplos = ex as string[];
    if (body.refazer !== undefined && typeof body.refazer !== "boolean") return falhar(roundId, { motivo: "refazer_invalido" }, {}, action);
  }
  // copy: toques e limite_caracteres andam JUNTOS (a 1a chamada fixa os dois na rodada)
  let params: { toques: number; limite: number } | null = null;
  if (action === "copy" && (body.toques !== undefined || body.limite_caracteres !== undefined)) {
    if (!(Number.isInteger(body.toques) && body.toques >= 1 && body.toques <= 3)) return falhar(roundId, { motivo: "toques_invalidos" }, {}, action);
    if (!(Number.isInteger(body.limite_caracteres) && body.limite_caracteres >= 100 && body.limite_caracteres <= 1000)) {
      return falhar(roundId, { motivo: "limite_de_caracteres_invalido" }, {}, action);
    }
    params = { toques: body.toques, limite: body.limite_caracteres };
  }

  const sbUrl = Deno.env.get("SUPABASE_URL");
  const sbKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  for (const [nome, v] of [["SUPABASE_URL", sbUrl], ["SUPABASE_SERVICE_ROLE_KEY", sbKey]]) {
    if (!v) return falhar(roundId, { motivo: "secret_ausente", detalhe: { segredo: nome } }, {}, action);
  }
  const sb = createClient(sbUrl!, sbKey!, {
    global: {
      fetch: (input: RequestInfo | URL, init?: RequestInit) => {
        const limiteDb = AbortSignal.timeout(DB_TIMEOUT_MS);
        return fetch(input, { ...init, signal: init?.signal ? AbortSignal.any([init.signal, limiteDb]) : limiteDb });
      },
    },
  });
  const c: Ctx = { sb, key: "", t0, now };
  if (action === "voice") return acaoVoz(c, roundId, dryRun, exemplos, body.refazer === true);
  if (action === "copy") return acaoCopy(c, roundId, dryRun, limite as number, params);
  return acaoScore(c, roundId, dryRun, limite as number);
}

// ── IA registro: cada chamada ao OpenRouter em ob_ia_chamadas (tarefa 13.0 de prd-alertas-acionaveis, 13.4) ── inicio
// Bloco IDENTICO em ob-eng-scan-posts, ob-li-engage e ob-cx-ai. O harness (fase2/edge-functions/openrouter-falhas-b2.harness.mjs)
// recorta daqui ate "── IA registro: fim", confere que os tres batem e que classificarOpenRouter e os RE_* sao byte a byte
// os do bloco comum da gen-li-copy/gen-email-copy (uma regra so para os avisos openrouter_*, que leem este registro).
// SO REGISTRA: a classificacao e o comportamento da edge nao mudam. O codigo gravado e o da RPC ob_ia_chamada_registrar
// (ob_ia_natureza), tirado da resposta crua: o HTTP (o do corpo, se vier), error.code, metadata.limit_source, Retry-After,
// finish_reason e usage. message/metadata de texto sao lidos so para decidir e descartados; nada de prompt, post, perfil,
// resposta ou dado de pessoa vai ao registro nem ao log (LGPD). acao = id do prompt; ref_id = o id da pessoa na fila (uuid).
// Nao atrasa nem quebra a edge: a RPC sai sem await (EdgeRuntime.waitUntil segura o worker ate ela voltar); erro do supabase-js
// ({data, error}, ele nao lanca) ou excecao viram uma linha de log so com codigos.
const IA_TRANSITORIOS = new Set(["orcamento_em_voo", "limite_de_requisicoes", "provedor_fora", "tempo_esgotado", "falha_de_rede", "resposta_sem_campo"]);

export function naturezaIA(codigo: string): string {
  if (codigo === "ok") return "ok";
  return IA_TRANSITORIOS.has(codigo) ? "transitorio" : "configuracao";
}

const RE_TOKEN = /^[A-Za-z0-9_.:-]{1,60}$/;
function tokenOuNulo(v: unknown): string | null {
  return typeof v === "string" && RE_TOKEN.test(v) ? v : null;
}
function inteiroOuNulo(v: unknown): number | null {
  return typeof v === "number" && Number.isInteger(v) && v >= 0 ? v : null;
}

// Sinais lidos (so para decidir, nunca gravados): message, code/type em texto, e a presenca de reasons/flagged_input/patterns.
const RE_CONTEUDO = /moderat|flagged|guardrail|polic|refus|block|injection|content|safety|violat|\[reasons\]/i;
const RE_CONTA_403 = /api.?key|\bkey\b|credential|unauthori[sz]ed|permission|forbidden|revoked|disabled|deactivat|not allowed to use|management/i;
const RE_POLITICA = /data.?(policy|collection)|privacy|zdr/i;
const RE_PARAMETRO = /parameter|structured|response.?format|json.?schema|not a valid model|invalid model|model.{0,40}(not found|does not exist|not supported)|no endpoints found/i;

export function classificarOpenRouter(status: number, erro: any, temRetryAfter: boolean): string {
  const ls = typeof erro?.metadata?.limit_source === "string" ? erro.metadata.limit_source : null;
  const sinal = [erro?.message, erro?.code, erro?.type, erro?.metadata?.reason].filter((x) => typeof x === "string").join(" ");
  const meta = erro?.metadata && typeof erro.metadata === "object" ? erro.metadata : {};
  const deConteudo = "reasons" in meta || "flagged_input" in meta || "patterns" in meta || RE_CONTEUDO.test(sinal);
  if (status === 401) return "chave_recusada";
  if (status === 402) {
    if (ls === "openrouter_key_limit") return "limite_da_chave";
    if (ls === "openrouter_in_flight_budget" && temRetryAfter) return "orcamento_em_voo";
    return "sem_credito";
  }
  if (status === 403) {
    if (ls === "openrouter_key_limit") return "limite_da_chave";
    if (ls) return "orcamento";
    if (deConteudo) return "pedido_recusado";            // texto de UMA pessoa: soma, nao freia
    if (RE_CONTA_403.test(sinal)) return "chave_recusada";
    return "pedido_recusado";                            // 403 sem sinal: na duvida soma (review M1)
  }
  if ((status === 400 || status === 404) && (RE_POLITICA.test(sinal) || RE_PARAMETRO.test(sinal))) return "modelo_indisponivel";
  if (status === 404) return "modelo_indisponivel";
  if (status === 408) return "tempo_esgotado";
  if (status === 429) return "limite_de_requisicoes";
  if (status === 503 && /routing requirements|no available model provider/i.test(sinal)) return "modelo_indisponivel";
  if (status >= 500) return "provedor_fora";
  if (status >= 400) return "pedido_recusado";
  return "provedor_fora";
}

export type RegistroIA = {
  codigo: string; http: number | null; limit_source: string | null; retry_after_s: number | null;
  tokens_in: number | null; tokens_out: number | null; custo: number | null;
};

export function registroSemChamadaIA(codigo: string): RegistroIA {
  return { codigo, http: null, limit_source: null, retry_after_s: null, tokens_in: null, tokens_out: null, custo: null };
}

// fetch que lancou: timeout (o AbortSignal.timeout da edge) ou rede. So o NOME do erro e lido.
export function registroDaExcecaoIA(e: unknown): RegistroIA {
  const nome = (e as { name?: string })?.name ?? "";
  return registroSemChamadaIA(nome === "TimeoutError" || nome === "AbortError" ? "tempo_esgotado" : "falha_de_rede");
}

// A mesma leitura do chamarOpenRouter do bloco comum, sobre o corpo que a edge ja leu (o texto, ou o objeto se ela usou
// r.json()): erro no topo ou em choices[0].error (mesmo com HTTP 200), finish_reason error/length e conteudo vazio. Conteudo
// nao vazio = ok (o que a edge faz depois com ele - parse, barreira, juiz - e dela).
export function registroDaRespostaIA(status: number, corpoOuTexto: unknown, retryAfter: string | null): RegistroIA {
  const r = registroSemChamadaIA("ok");
  r.http = status;
  const ra = typeof retryAfter === "string" ? retryAfter.trim() : "";
  r.retry_after_s = /^\d{1,6}$/.test(ra) ? Number(ra) : null;
  let corpo: any = corpoOuTexto;
  if (typeof corpoOuTexto === "string") {
    try { corpo = JSON.parse(corpoOuTexto); } catch (_e) { corpo = null; } // nunca logar o erro do parse: o V8 cita a entrada
  }
  corpo = corpo && typeof corpo === "object" ? corpo : null;
  const escolha = Array.isArray(corpo?.choices) ? corpo.choices[0] : null;
  const fr = tokenOuNulo(escolha?.finish_reason);
  const u = corpo?.usage;
  r.tokens_in = inteiroOuNulo(u?.prompt_tokens);
  r.tokens_out = inteiroOuNulo(u?.completion_tokens);
  r.custo = typeof u?.cost === "number" && Number.isFinite(u.cost) && u.cost >= 0 ? u.cost : null;
  const erro = corpo?.error ?? (escolha?.error && typeof escolha.error === "object" ? escolha.error : null);
  if (status < 200 || status > 299 || erro) {
    const codigoNoCorpo = Number(erro?.code);
    const efetivo = Number.isInteger(codigoNoCorpo) && codigoNoCorpo >= 100 && codigoNoCorpo <= 599 ? codigoNoCorpo : status;
    r.http = efetivo;
    const ls = erro?.metadata?.limit_source;
    r.limit_source = typeof ls === "string" && /^[a-z][a-z0-9_]{0,59}$/.test(ls) ? ls : null;
    r.codigo = classificarOpenRouter(efetivo, erro, ra !== "");
    return r;
  }
  if (fr === "error") { r.codigo = "provedor_fora"; return r; }
  if (fr === "length") { r.codigo = "resposta_sem_campo"; return r; }
  const content = escolha?.message?.content;
  if (typeof content !== "string" || !content.trim()) r.codigo = "resposta_sem_campo";
  return r;
}

const RE_IA_ACAO = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,119}$/;
const RE_IA_MODELO = /^[A-Za-z0-9][A-Za-z0-9._:/@~+-]{0,119}$/;
const RE_IA_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Dispara e NAO espera: devolve a promessa (so para teste); quem chama ignora. Nunca lanca, nunca rejeita.
export function registrarChamadaIA(sb: any, edge: string, acao: unknown, modelo: unknown, reg: RegistroIA, maxTokens: number | null, refId: unknown): Promise<void> {
  const log = (erro: string) => console.error(`${edge} passo=registro_ia codigo=${reg.codigo} erro=${erro}`);
  let pendente: Promise<void>;
  try {
    const p: Record<string, unknown> = { edge, codigo: reg.codigo, natureza: naturezaIA(reg.codigo) };
    if (typeof acao === "string" && RE_IA_ACAO.test(acao)) p.acao = acao;
    if (typeof modelo === "string" && RE_IA_MODELO.test(modelo)) p.modelo = modelo;
    if (reg.http !== null) p.http = reg.http;
    if (reg.limit_source) p.limit_source = reg.limit_source;
    if (reg.retry_after_s !== null) p.retry_after_s = reg.retry_after_s;
    if (reg.tokens_in !== null) p.tokens_in = reg.tokens_in;
    if (reg.tokens_out !== null) p.tokens_out = reg.tokens_out;
    if (reg.custo !== null) p.custo = reg.custo;
    if (typeof maxTokens === "number" && Number.isInteger(maxTokens) && maxTokens > 0) p.max_tokens = maxTokens;
    if (typeof refId === "string" && RE_IA_UUID.test(refId)) p.ref_id = refId;
    pendente = Promise.resolve(sb.rpc("ob_ia_chamada_registrar", { p })).then(
      (res: any) => { if (res?.error) log(tokenOuNulo(res.error.code) ?? "?"); },
      () => log("excecao"),
    );
  } catch (_e) {
    log("excecao");
    pendente = Promise.resolve();
  }
  try {
    const rt = (globalThis as any).EdgeRuntime;
    if (rt && typeof rt.waitUntil === "function") rt.waitUntil(pendente);
  } catch (_e) { /* sem waitUntil a promessa segue sozinha */ }
  return pendente;
}
// Atalho que tambem nunca lanca: le a resposta que a edge ja leu (status, corpo/texto, Retry-After do Response) e registra.
export function registrarRespostaIA(sb: any, edge: string, acao: unknown, modelo: unknown, status: number, corpoOuTexto: unknown, resp: unknown, maxTokens: number | null, refId: unknown): Promise<void> {
  let reg: RegistroIA;
  try {
    let ra: string | null = null;
    try { const v = (resp as any)?.headers?.get?.("retry-after"); ra = typeof v === "string" ? v : null; } catch (_e) { ra = null; }
    reg = registroDaRespostaIA(status, corpoOuTexto, ra);
  } catch (_e) {
    reg = registroSemChamadaIA("resposta_sem_campo");
  }
  return registrarChamadaIA(sb, edge, acao, modelo, reg, maxTokens, refId);
}
// ── IA registro: fim

Deno.serve((req) => handler(req));
