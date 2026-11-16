// O cliente da edge fina `ob-cx-site-local` (prd-site-empresa-e-ofertas, 9.5 e 9.6): o `createClient` que o codigo da
// edge recebe no leitor. O leitor NUNCA tem a service role: o que o codigo pedia ao banco por `sb.rpc` e `sb.from` vai a
// edge fina, com o segredo proprio dela (header x-cx-site-local), e so as quatro coisas que a leitura usa:
//   rpc ob_cx_site_claim           -> {action: "claim", worker_id, round_id, lease_s} (UMA rodada - o lease da analise)
//   rpc ob_cx_site_apply           -> {action: "apply", job_id, claim_id, resultado, custo}
//   rpc ob_cx_site_worker_release  -> {action: "release", worker_id}
//   from prompts / prompt_configs / ob_offers_luby -> {action: "insumos"} (uma vez por poll), so leitura
// Qualquer outra RPC = recusa (PGRST202): o codigo da edge a trata como erro de banco e para. O Storage recusa o upload
// (nada sai do computador; a regra do texto que nao fica fecha na 10.0). O kick nao existe aqui: o laco do leitor e o
// kick (o codigo da edge nao o chama no modo local).
// O modelo do prompt_configs (o id do OpenRouter) e trocado pelo modelo da CONFIGURACAO DO LEITOR (Sonnet, decisao B):
// e ele que vai no pedido ao adaptador do claude -p e no custo quando a IA falha.
// Erros no formato do supabase-js ({code, message}) para o `rpcFailure` do codigo da edge classificar como hoje:
// edge fina inalcancavel ou 503 = PGRST000 (db_indisponivel, passageiro); 401 = PGRST301 (db_erro: configuracao);
// a recusa do banco que a edge fina repassa vem com o codigo e a mensagem do banco.
export const EDGE_FINA = "ob-cx-site-local";
export const CABECALHO = "x-cx-site-local";
export const TIMEOUT_MS = 15_000;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function criarClienteFino({ url, segredo, fetchBase = globalThis.fetch, modelo = "sonnet" }) {
  const alvo = String(url).replace(/\/+$/, "") + "/functions/v1/" + EDGE_FINA;
  let insumos = null;

  async function chamar(corpo) {
    let r;
    try {
      r = await fetchBase(alvo, { method: "POST", headers: { "Content-Type": "application/json", [CABECALHO]: segredo },
        body: JSON.stringify(corpo), signal: AbortSignal.timeout(TIMEOUT_MS) });
    } catch {
      return { data: null, error: { code: "PGRST000", message: "edge_fina_inalcancavel" } };
    }
    let b = null;
    try { b = await r.json(); } catch { b = null; }
    if (r.ok && b && b.ok === true) return { data: b.data ?? null, error: null };
    const banco = b && typeof b.erro_banco === "object" && b.erro_banco ? b.erro_banco : null;
    if (banco) return { data: null, error: { code: String(banco.code ?? ""), message: String(banco.message ?? "") } };
    const motivo = String(b?.motivo ?? "edge_fina_" + r.status);
    if (r.status === 401) return { data: null, error: { code: "PGRST301", message: motivo } };
    if (r.status === 503 || r.status === 502 || r.status === 504) return { data: null, error: { code: "PGRST000", message: motivo } };
    return { data: null, error: { code: "PGRST500", message: motivo } };
  }
  const recusa = (codigo, msg) => ({ data: null, error: { code: codigo, message: msg } });

  async function rpc(nome, a = {}) {
    if (nome === "ob_cx_site_claim") {
      if (a.p_dry_run !== false || !Array.isArray(a.p_rounds) || a.p_rounds.length !== 1 || !UUID.test(String(a.p_rounds[0]))) {
        return recusa("22023", "rodada_obrigatoria: o leitor pega trabalho de UMA analise");
      }
      return chamar({ action: "claim", worker_id: a.p_worker_id, round_id: a.p_rounds[0], lease_s: a.p_lease_s });
    }
    if (nome === "ob_cx_site_apply") {
      return chamar({ action: "apply", job_id: a.p_job_id, claim_id: a.p_claim_id, resultado: a.p_resultado, custo: a.p_custo });
    }
    if (nome === "ob_cx_site_worker_release") return chamar({ action: "release", worker_id: a.p_worker_id });
    return recusa("PGRST202", "rpc_fora_do_leitor");
  }

  async function lerInsumos() {
    if (!insumos) {
      const r = await chamar({ action: "insumos" });
      if (r.error) return r;
      insumos = r.data ?? {};
    }
    return { data: insumos, error: null };
  }

  function from(tabela) {
    const filtros = {};
    const responder = async (unico) => {
      const ins = await lerInsumos();
      if (ins.error) return { data: null, error: ins.error };
      const d = ins.data;
      if (tabela === "prompts") {
        const p = d.prompts?.[filtros.id];
        return { data: p ? { prompt: p.prompt } : null, error: null };
      }
      if (tabela === "prompt_configs") {
        const p = d.prompts?.[filtros.prompt_id];
        return { data: p ? { llm_model: modelo, temperature: p.temperature ?? null, active: p.active === true } : null, error: null };
      }
      if (tabela === "ob_offers_luby" && !unico) return { data: Array.isArray(d.ofertas) ? d.ofertas : [], error: null };
      return recusa("PGRST205", "tabela_fora_do_leitor");
    };
    const api = {
      select() { return api; },
      eq(c, v) { filtros[c] = v; return api; },
      not() { return api; },
      order() { return api; },
      maybeSingle: () => responder(true),
      then: (ok, falha) => responder(false).then(ok, falha),
    };
    return api;
  }

  const storage = {
    from: () => ({
      upload: async () => ({ data: null, error: { message: "upload_recusado_no_leitor" } }),
      remove: async () => ({ data: null, error: { message: "remove_recusado_no_leitor" } }),
    }),
  };

  return {
    rpc, from, storage,
    // o que o laco do leitor usa (fora do codigo da edge)
    pendencia: (roundId) => chamar({ action: "pendencia", round_id: roundId }),
    purga: () => chamar({ action: "purga" }),
  };
}
