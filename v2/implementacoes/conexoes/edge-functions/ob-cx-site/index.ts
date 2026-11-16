// ob-cx-site — DESLIGADA (prd-site-empresa-e-ofertas, tarefa 9.8, decisão D da dona).
//
// A leitura do site saiu da nuvem: a home e o aprofundamento são lidos no computador de quem roda a análise, pelo leitor
// local (plugins/outbound-campaigns/skills/campanha-conexoes/leitor/), que fala com o banco pela edge fina
// `ob-cx-site-local`. Esta edge fica publicada só para responder 410 a quem ainda a chamar — o `ob_cx_site_kick()` que a
// skill 0.7.1 chama (até a 11.0 mudar o kick) e qualquer chamada esquecida. Ela não lê segredo, não abre o banco, não
// chama provedor e não lê o corpo do pedido: qualquer método, qualquer cabeçalho, a mesma resposta.
//
// O código da nuvem (v12, md5 b6ff37de…) fica como registro em `v12-nuvem.ts`, nesta pasta. Apagar esta edge, o bucket
// `cx-sites` e a chave CRAWL4AI_API_KEY é gesto da dona, depois da 13.0. A OPENROUTER_API_KEY FICA: a `ob-cx-ai` e o
// `gen-li-copy` a usam.

const CORPO = JSON.stringify({
  ok: false,
  erro: "desligada",
  motivo: "a leitura do site saiu da nuvem: quem le e o leitor local (ob-cx-site-local)",
});

Deno.serve(() =>
  new Response(CORPO, { status: 410, headers: { "content-type": "application/json; charset=utf-8" } })
);
