# Gustavo Henrique Moraes Filho

- **GitHub:** @GustavoHMFilho
- **Curso e periodo:** Sistemas de Informacao, 8o periodo
- **Linguagem que voce domina melhor:** Python, C++ e JavaScript
- **Ja usou Linux no dia a dia?** um pouco
- **Ja usou Docker?** um pouco
- **O que voce espera desta disciplina:** aprender DevOps na pratica e sair
  da disciplina com um conhecimento solido para aplicar nos projetos que eu
  desenvolvo.

## Diagnostico DORA do meu ultimo projeto

Projeto analisado: uma plataforma de area de membros desenvolvida para uma
empresa.

- **Frequencia de implantacao:** alta. O sistema foi para producao mais de
  10 vezes ao longo do projeto, com entregas incrementais para o cliente.

- **Lead time para mudancas:** curto. Depois que eu terminava uma mudanca no
  codigo, ela chegava rapido ao usuario, sem uma fila longa de espera entre
  o desenvolvimento e a entrega.

- **Tempo de restauracao:** ruim. Quando algo quebrava em uso, levava horas
  para o sistema voltar a funcionar normalmente.

- **Taxa de falha em mudancas:** alta. Cerca de 5 das mais de 10 entregas
  quebraram algo que antes funcionava, ou seja, perto de metade.

### Qual metrica era a pior, e por que

A pior metrica era o tempo de restauracao, e ela estava diretamente ligada
a alta taxa de falha. O motivo principal e que eu so descobria que algo
tinha quebrado quando o cliente reclamava. Nao havia nenhum monitoramento
ou alerta avisando que uma entrega tinha dado problema, entao o relogio da
falha ja comecava a correr muito antes de eu saber que ela existia. Quando
a reclamacao chegava, eu ainda precisava entender o que tinha mudado,
achar o erro e subir a correcao, o que somava horas. Ou seja, o projeto era
rapido para entregar, mas nao tinha nenhuma rede de seguranca para detectar
e reverter falhas. Entregar rapido sem perceber quando quebra fez com que a
velocidade virasse mais incidentes, e nao mais valor para o usuario.

---

> Guarde este arquivo. Na **semana 15** voce vai reler o que escreveu hoje e
> refazer o mesmo diagnostico sobre a plataforma que tera construido. A
> diferenca entre os dois textos e, na pratica, o que voce aprendeu no semestre.
