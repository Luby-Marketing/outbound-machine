# Monta o envio dos mutantes da suíte da tarefa 2.0: alertas_02_reconcile_v2.mutantes.sql com o
# marcador da suíte trocado pelos bytes de alertas_02_reconcile_v2.test.sql (LF), a partir do `do $mut$`.
# Uso: PYTHONIOENCODING=utf-8 python alertas_02_reconcile_v2.mutantes.py <saida.sql>
import sys, hashlib, os
sys.stdout.reconfigure(encoding='utf-8', newline='\n')
B = os.path.dirname(os.path.abspath(__file__))
run = open(B + r'\alertas_02_reconcile_v2.mutantes.sql', encoding='utf-8', newline='').read()
suite = open(B + r'\alertas_02_reconcile_v2.test.sql', encoding='utf-8', newline='').read()
assert '\r' not in run and '\r' not in suite
assert '$A02$' not in suite and '$mut$' not in suite
assert run.count('__SUITE__') == 1
out = run.replace('__SUITE__', suite)
# o envio é só o bloco do (sem o cabeçalho de comentários, que menciona a palavra-chave do placeholder)
out = out[out.index('do $mut$'):]
open(sys.argv[1], 'w', encoding='utf-8', newline='\n').write(out)
print('suite md5', hashlib.md5(suite.encode('utf-8')).hexdigest(), 'bytes', len(suite.encode('utf-8')))
print('runner md5', hashlib.md5(run.encode('utf-8')).hexdigest())
print('composto bytes', len(out.encode('utf-8')))
