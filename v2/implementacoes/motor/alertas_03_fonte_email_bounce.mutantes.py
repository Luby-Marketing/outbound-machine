# Monta o envio dos mutantes da suíte da tarefa 3.0: alertas_03_fonte_email_bounce.mutantes.sql com o marcador
# da suíte trocado pelos bytes de alertas_03_fonte_email_bounce.test.sql (LF), a partir do `do $mut$`.
# Uso: PYTHONIOENCODING=utf-8 python alertas_03_fonte_email_bounce.mutantes.py <saida.sql> <lote 1|2|3>
#   lote 1 = M0 + X* (detector); lote 2 = M0 + L* (limites) + N* (níveis);
#   lote 3 = M0 + B* (envios) + Q* (motivo) + R* (reconcile) + G* (posted_at). Cada lote cabe nos 120 s do execute_sql.
import sys, hashlib, os
sys.stdout.reconfigure(encoding='utf-8', newline='\n')
B = os.path.dirname(os.path.abspath(__file__))
run = open(os.path.join(B, 'alertas_03_fonte_email_bounce.mutantes.sql'), encoding='utf-8', newline='').read()
suite = open(os.path.join(B, 'alertas_03_fonte_email_bounce.test.sql'), encoding='utf-8', newline='').read()
assert '\r' not in run and '\r' not in suite
assert '$A03$' not in suite and '$mut$' not in suite
assert run.count('__SUITE__') == 1 and run.count('__LOTE__') == 1
LOTES = {'1': "array['X']", '2': "array['L', 'N']", '3': "array['B', 'Q', 'R', 'G']"}
out = run.replace('__SUITE__', suite).replace('__LOTE__', LOTES[sys.argv[2]])
# o envio é só o bloco do (sem o cabeçalho de comentários, que menciona o marcador)
out = out[out.index('do $mut$'):]
open(sys.argv[1], 'w', encoding='utf-8', newline='\n').write(out)
print('suite md5', hashlib.md5(suite.encode('utf-8')).hexdigest(), 'bytes', len(suite.encode('utf-8')))
print('runner md5', hashlib.md5(run.encode('utf-8')).hexdigest())
print('composto bytes', len(out.encode('utf-8')))
