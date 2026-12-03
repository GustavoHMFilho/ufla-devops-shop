# Autopsia: Knight Capital (01/08/2012)

**Autor:** Gustavo Henrique Moraes Filho (@GustavoHMFilho)
**Fonte primaria:** https://www.sec.gov/files/litigation/admin/2013/34-70694.pdf
**Data de acesso:** 02/12/2026

## 1. O que aconteceu

A Knight Capital, uma corretora americana, atualizou o seu sistema de envio de ordens (SMARS), que roda em oito servidores.
A atualização foi copiada à mão, servidor por servidor, em dias seguidos a partir de 27/07/2012, e um técnico esqueceu o oitavo.
Nesse servidor continuou ativo um código antigo, sem uso desde 2003, que a versão nova "religava" sem querer.
No dia 01/08, às 9h30, a bolsa abriu e esse servidor comprou e vendeu ações sem parar durante 45 minutos.
Ninguém sabia de onde vinham as ordens; quando o sistema foi parado, o prejuízo passava de US$ 460 milhões.

## 2. Qual das Tres Vias falhou

**Feedback.** O sistema avisou antes de quebrar, e o aviso não chegou a ninguém em forma de alerta.
Segundo a SEC (§19), antes da abertura do mercado o SMARS enviou 97 e-mails automáticos citando "Power Peg
disabled", e a própria Knight "did not design these types of messages to be system alerts". O sinal existia,
estava perto da origem e chegou antes da abertura do mercado, ou seja, antes do dano. Faltou transformá-lo em alarme para alguém com
poder de agir. Depois da abertura, o feedback continuou cego: o §24 diz que a equipe "could not quickly
determine the nature or source of the positions". A Segunda Via pede encurtar e amplificar o retorno, e aqui
o retorno foi produzido e descartado.

## 3. Quais metricas DORA teriam denunciado antes

- **Frequência de implantação (baixa):** o código do Power Peg ficou parado no SMARS de 2003 a 2012
  "present and callable" (§13). Quem implanta com frequência remove código morto no caminho; nove anos de
  código esquecido em produção mostram que o sistema mudava pouco e em lotes grandes, então cada mudança
  mexia em mais coisas que ninguém lembrava como funcionavam.
- **Lead time para mudanças (alto):** a implantação levou vários dias, "in stages [...] on successive days"
  (§15), feita à mão e sem procedimento escrito (§26). Um lead time medido em dias, com etapas manuais, é o
  número que denuncia o risco: cada etapa manual é um ponto onde algo pode ficar para trás sem ninguém ver.
  Foi exatamente o que aconteceu com o oitavo servidor.
- **Tempo de restauração (ruim já antes do incidente):** a Knight não tinha procedimento de resposta a
  incidente (§27) nem forma de parar o SMARS diante do próprio comportamento anômalo (§21). Mesmo sem o
  número medido, essa ausência garante um tempo de restauração alto. Isso se confirmou: a primeira tentativa
  de correção, desinstalar o código novo dos sete servidores certos, "worsened the problem" (§27).

## 4. Qual pratica do semestre teria evitado -- e em que semana

**Semana 4 — automação de deploy com shell script (Linux II, Atividade 3).** O erro não foi de programação,
foi de cópia: um humano repetindo o mesmo passo oito vezes. Um script de deploy que percorre a lista de
servidores, copia o mesmo artefato e, no fim, confere a versão instalada em cada um (por hash ou número de
versão) teria terminado com erro ao encontrar o oitavo servidor diferente, antes da abertura do mercado. O
script também substitui a "segunda revisão humana" que a Knight não tinha (§15): a verificação passa a
fazer parte do processo, e não depende de alguém lembrar. Nas semanas 7 e 8 essa mesma lógica vira pipeline
de CI/CD; mas o que barraria este caso já é o passo da semana 4.

## 5. A cultura do relatorio: generativa ou patologica?

**Patológica**, no que o relatório revela sobre a Knight. Na tipologia de Westrum, a cultura patológica é
aquela em que a informação não flui e os mensageiros são ignorados. O relatório mostra exatamente isso: os
alertas existiam, mas "these notifications were not acted upon before the market opened" (§19), e a empresa
"did not have supervisory procedures concerning incident response" (§27). Não havia canal para a informação
chegar a quem decide, nem regra dizendo quem deveria decidir.

Vale uma ressalva: o documento é uma ordem da SEC, não um postmortem escrito pela própria empresa, e por isso
o tom é de responsabilização, com multa de US$ 12 milhões. Mesmo assim, o vocabulário aponta para o sistema e
não para o funcionário: a frase-chave não é "o técnico errou", e sim "Knight had no written procedures that
required such a review" (§15). Na leitura que a aula propôs, o relatório culpa a falta de barreiras, e não a
pessoa que tropeçou nelas.
