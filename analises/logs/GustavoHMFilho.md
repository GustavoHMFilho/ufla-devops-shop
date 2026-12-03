# Analise de access.log -- Gustavo Henrique Moraes Filho (@GustavoHMFilho)

**Linhas analisadas:** 516866 dados/access.log

Todas as contagens usam o campo certo da linha (`$9` para status, `$7` para caminho,
`$1` para IP), nunca texto solto. Exemplo da armadilha: `grep -c ' 500 '` devolve 4921,
mas os erros 500 de verdade (`$9==500`) são 4849 -- os outros 72 são respostas com 500 bytes.

## 1. Volume e falha

```bash
awk '{t++} $9 ~ /^4/ {c4++} $9 ~ /^5/ {c5++} END {printf "total: %d\n4xx:   %d (%.2f%%)\n5xx:   %d (%.2f%%)\nfalhas: %d (%.2f%%)\n", t, c4, 100*c4/t, c5, 100*c5/t, c4+c5, 100*(c4+c5)/t}' dados/access.log
```

```
total: 516866
4xx:   6162 (1.19%)
5xx:   11749 (2.27%)
falhas: 17911 (3.47%)
```

Detalhe por código:

```bash
awk '{print $9}' dados/access.log | sort | uniq -c | sort -rn
```

```
 498955 200
   6900 503
   4849 500
   4501 404
   1661 403
```

**Leitura:** 3,47% das requisições falharam. O que pesa é o 5xx (2,27%), que é culpa
do servidor, e não o 4xx; e dentro do 5xx o maior bloco é 503, não 500 -- as perguntas 2 e 3
mostram que são dois problemas diferentes.

## 2. Os 10 IPs mais frequentes

```bash
awk '{print $1}' dados/access.log | sort | uniq -c | sort -rn | head -10
```

```
  88400 203.0.113.47
   1788 192.0.2.245
   1772 192.0.2.171
   1771 192.0.2.81
   1771 192.0.2.225
   1771 192.0.2.16
   1767 192.0.2.138
   1762 192.0.2.222
   1757 192.0.2.45
   1753 192.0.2.166
```

O primeiro está ~50 vezes acima do segundo. Investigando o 203.0.113.47 -- o que ele pede,
com que user-agent, em que horário e o que recebe:

```bash
awk '$1 == "203.0.113.47" {print $7}' dados/access.log | sort | uniq -c | sort -rn
```

```
  22224 /api/busca?q=mochila
  22161 /api/busca?q=tenis
  22090 /api/busca?q=camiseta
  21925 /api/busca?q=fone
```

```bash
grep '^203\.0\.113\.47 ' dados/access.log | awk -F'"' '{print $6}' | sort | uniq -c
```

```
  88400 curl/8.5.0
```

```bash
awk '$1 == "203.0.113.47" {print $4}' dados/access.log | cut -d: -f2 | sort | uniq -c
```

```
  30940 22
  57460 23
```

```bash
awk '$1 == "203.0.113.47" {print $4}' dados/access.log | cut -d: -f2-3 | sort | uniq -c | sort -rn | head -3
```

```
   1021 23:44
   1017 23:00
   1015 23:32
```

```bash
awk '$9 == 503 {print $1}' dados/access.log | sort | uniq -c
```

```
   6900 203.0.113.47
```

**Leitura:** o 203.0.113.47 é um robô raspando a busca, não um usuário. Ele é suspeito por
quatro motivos: (1) só pede `/api/busca` com quatro termos fixos, sem nunca abrir uma página,
CSS ou imagem; (2) o user-agent é `curl/8.5.0` em 100% das chamadas, enquanto os outros IPs
alternam navegadores reais; (3) aparece só entre 22h e 23h59, a ~1.000 requisições por minuto
(~12 por segundo), ritmo que nenhum humano mantém; (4) ele recebeu **todos** os 6.900 erros 503
do log. Sozinho, gerou 88.400 linhas -- 17% do tráfego do dia em duas horas. Os outros nove
IPs do top 10 têm ~1.770 requisições espalhadas ao longo do dia, mix normal de páginas e
navegadores: são clientes legítimos.

## 3. O endpoint quebrado

```bash
awk '$9 == 500 {print $7}' dados/access.log | sort | uniq -c | sort -rn | head -5
```

```
   3620 /api/relatorio/gerar
    228 /
    167 /api/produtos
    160 /produtos
    150 /produtos/detalhe
```

```bash
awk '$7 == "/api/relatorio/gerar" {total++; if ($9 == 500) erro++} END {printf "total: %d  erros 500: %d  (%.1f%%)\n", total, erro, 100*erro/total}' dados/access.log
```

```
total: 10400  erros 500: 3620  (34.8%)
```

```bash
awk '$7 == "/api/relatorio/gerar" {split($4, t, ":"); n[t[2]]++; if ($9 == 500) e[t[2]]++} END {for (h in n) printf "%sh  %4d chamadas  %4d erros 500  %5.1f%%\n", h, n[h], e[h], 100*e[h]/n[h]}' dados/access.log | sort
```

```
00h    89 chamadas    38 erros 500   42.7%
01h    64 chamadas    18 erros 500   28.1%
02h    23 chamadas     9 erros 500   39.1%
03h    23 chamadas     6 erros 500   26.1%
04h    29 chamadas    16 erros 500   55.2%
05h    28 chamadas     3 erros 500   10.7%
06h    97 chamadas    35 erros 500   36.1%
07h   240 chamadas    85 erros 500   35.4%
08h   481 chamadas   157 erros 500   32.6%
09h   650 chamadas   222 erros 500   34.2%
10h   725 chamadas   244 erros 500   33.7%
11h   795 chamadas   271 erros 500   34.1%
12h   799 chamadas   287 erros 500   35.9%
13h   760 chamadas   279 erros 500   36.7%
14h   763 chamadas   245 erros 500   32.1%
15h   798 chamadas   271 erros 500   34.0%
16h   742 chamadas   270 erros 500   36.4%
17h   652 chamadas   222 erros 500   34.0%
18h   611 chamadas   234 erros 500   38.3%
19h   595 chamadas   203 erros 500   34.1%
20h   456 chamadas   166 erros 500   36.4%
21h   346 chamadas   119 erros 500   34.4%
22h   347 chamadas   119 erros 500   34.3%
23h   287 chamadas   101 erros 500   35.2%
```

**Leitura:** `/api/relatorio/gerar` concentra 3.620 dos 4.849 erros 500 (75%). Ele não quebra
sempre: quebra em **34,8%** das chamadas, e essa taxa fica perto de 35% tanto com 30 chamadas
por hora de madrugada quanto com 800 ao meio-dia. Se fosse carga, a taxa subiria com o
volume; como não sobe, é defeito intermitente no próprio endpoint. Nos outros caminhos o 500
é ruído (em `/`, por exemplo, 228 de 71.682 chamadas, 0,3%).

## 4. A hora do pico

```bash
awk '{print $4}' dados/access.log | cut -d: -f2 | sort | uniq -c
```

```
   3262 00
   1967 01
   1810 02
   1471 03
   1498 04
   1844 05
   3904 06
   9759 07
  19519 08
  27621 09
  30869 10
  32526 11
  31895 12
  29952 13
  31225 14
  32529 15
  30886 16
  28575 17
  25996 18
  22807 19
  18860 20
  15577 21
  43979 22
  68535 23
```

A mesma distribuição sem o robô da pergunta 2:

```bash
awk '$1 != "203.0.113.47" {print $4}' dados/access.log | cut -d: -f2 | sort | uniq -c | sort -rn | head -3
```

```
  32529 15
  32526 11
  31895 12
```

**Leitura:** o "pico" aparente é às 23h (68.535 requisições), seguido das 22h -- mas isso é
artefato do robô: sem ele, 22h e 23h caem para ~13 mil e ~11 mil. O tráfego humano tem
outro formato: sobe a partir das 7h, fica num platô entre 10h e 16h e o pico real é às
**15h (32.529)**. Quem olhasse só o vencedor dimensionaria o servidor para o robô.

## 5. Alguém batendo na porta

```bash
awk '$7 ~ /^\/(admin|\.env|\.git|wp-login|phpmyadmin)/' dados/access.log | wc -l
```

```
2080
```

```bash
awk '$7 ~ /^\/(admin|\.env|\.git|wp-login|phpmyadmin)/ {print $7, $9}' dados/access.log | sort | uniq -c | sort -rn
```

```
    382 /admin/login 404
    368 /wp-login.php 404
    356 /.git/config 404
    343 /.env 404
    318 /phpmyadmin/index.php 404
    313 /admin 404
```

```bash
awk '$7 ~ /^\/(admin|\.env|\.git|wp-login|phpmyadmin)/ {print $1}' dados/access.log | sort | uniq -c | sort -rn
```

```
   1053 198.51.100.9
   1027 198.51.100.23
```

```bash
grep -E '"(GET|POST) /(admin|\.env|\.git|wp-login|phpmyadmin)' dados/access.log | awk -F'"' '{print $6}' | sort | uniq -c
```

```
   2080 python-requests/2.32.3
```

```bash
awk '$7 ~ /^\/(admin|\.env|\.git|wp-login|phpmyadmin)/ {print $4}' dados/access.log | cut -d: -f2 | sort | uniq -c
```

```
    518 02
    497 03
    518 04
    547 05
```

**Leitura:** 2.080 tentativas, de **2 IPs distintos** (198.51.100.9 e 198.51.100.23, mesma
faixa), com `python-requests`, entre 2h e 5h59 -- um scanner automatizado procurando painel
de admin, WordPress, phpMyAdmin e segredos (`.env`, `.git/config`). O servidor respondeu
**404 a todas**: nada vazou. É ruído típico de internet, mas os dois IPs não fizeram mais
nada além disso e podem ser bloqueados sem custo.

## Conclusao: minha primeira acao como operador de plantao

Bloquear (ou limitar por taxa) o IP 203.0.113.47 no Nginx, agora. Os dados mostram que ele
é um robô `curl` que, entre 22h e meia-noite, despejou 88.400 buscas -- 17% do tráfego do
dia em duas horas, ~12 por segundo -- e é ele quem está recebendo os 6.900 erros 503: o
servidor já está saturado na busca, que é justamente o endpoint mais usado pelos clientes
reais. Bloquear é reversível, afeta um único cliente que não é humano e devolve capacidade
imediatamente. O `/api/relatorio/gerar` (35% de erro 500) é mais grave para o produto, mas
falha o dia inteiro, não piorou esta noite e se resolve com correção de código: vira um
chamado para o time responsável de manhã, não uma ação de madrugada. Os scanners de
`.env`/`wp-login` levaram 404 em tudo e podem entrar no mesmo bloqueio, sem urgência.
