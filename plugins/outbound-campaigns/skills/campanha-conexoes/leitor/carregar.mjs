// O carregador do codigo da edge no leitor (prd-site-empresa-e-ofertas, 9.5): o MESMO mecanismo do harness da 043 -
// o import remoto do supabase-js trocado pelo `createClient` que o leitor da (o cliente da edge fina), um `Deno` global
// com o `env` do leitor e o `serve` mudo (a ultima linha da edge abriria um servidor). O arquivo e copiado para uma
// pasta temporaria (o Node le TypeScript pela extensao, com o type-stripping) e importado de la.
import { readFileSync, writeFileSync, mkdtempSync, mkdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath, pathToFileURL } from "node:url";

export const CODIGO = join(dirname(fileURLToPath(import.meta.url)), "ob-cx-site.ts");
export const IMPORT_REMOTO = /^import \{ createClient \}.*$/m;

// env: (nome) => valor; criarCliente: (url, chave, opcoes) => o cliente; pasta: onde a copia do codigo fica
export async function carregarEdge({ src = CODIGO, env, criarCliente, pasta = tmpdir() } = {}) {
  globalThis.Deno = { env: { get: (k) => env(k) }, serve: () => {} };
  globalThis.__createClient = criarCliente;
  const texto = readFileSync(src, "utf8");
  if (!IMPORT_REMOTO.test(texto)) throw new Error("carregar: o codigo nao tem o import do supabase-js a trocar");
  const shim = texto.replace(IMPORT_REMOTO, "const createClient = globalThis.__createClient;");
  if (shim.includes("esm.sh")) throw new Error("carregar: import remoto nao foi substituido");
  mkdirSync(pasta, { recursive: true });
  const arq = join(mkdtempSync(join(pasta, "codigo-")), "index.ts");
  writeFileSync(arq, shim);
  return await import(pathToFileURL(arq).href);
}
