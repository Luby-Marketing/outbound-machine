// ob-cx-probe-apify v2 — SONDA DESATIVADA (review m8 da tarefa 3.0 de prd-campanha-conexoes).
//
// A v1 (as tres provas da 3.1, guardada em sonda-v1.ts) aceitava `start` sem maxTotalChargeUsd. As provas
// estao registradas no contrato CX-34; esta versao so responde 410, sem ler segredo, banco nem Apify.
// O MCP nao apaga edge: o gesto final e da dona, pelo painel (Edge Functions -> ob-cx-probe-apify -> Delete).

Deno.serve(() =>
  new Response(JSON.stringify({ ok: false, motivo: "sonda_desativada", o_que_fazer: "Apagar esta edge pelo painel." }), {
    status: 410, headers: { "Content-Type": "application/json" },
  })
);
