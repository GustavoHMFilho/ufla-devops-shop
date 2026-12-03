# syntax=docker/dockerfile:1
#
# ufla-devops-shop -- imagem da Atividade 4 (DevOps na Pratica, DCC/UFLA)
#
#   docker build -t ufla-shop:1.0 .
#   docker run -d --name loja -p 8000:8000 ufla-shop:1.0
#
# Dois estagios, os dois em python:3.12-alpine:
#   build  -> cria um venv em /opt/venv e instala SO o requirements.txt
#   final  -> recebe so o venv pronto + app/ + static/, roda como nao-root
# O que fica para tras no estagio de build: cache do pip, requirements-dev,
# testes e qualquer ferramenta de instalacao.

############################
# Estagio 1: dependencias
############################
FROM python:3.12-alpine AS build

ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

RUN python -m venv /opt/venv
# Copia so o requirements.txt primeiro: enquanto ele nao mudar, esta camada
# vem do cache e mudar o codigo nao reinstala nada.
COPY requirements.txt /tmp/requirements.txt
RUN /opt/venv/bin/pip install -r /tmp/requirements.txt \
 && /opt/venv/bin/pip uninstall -y pip setuptools \
 && find /opt/venv -type d -name '__pycache__' -prune -exec rm -rf '{}' +

############################
# Estagio 2: imagem final
############################
FROM python:3.12-alpine

ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    SQLITE_PATH=/dados/loja.db

# Usuario sem privilegio, com UID fixo; /dados e o unico lugar gravavel
# (o SQLite do modo autonomo). O codigo fica com dono root: o processo le,
# mas nao consegue alterar.
RUN addgroup -S -g 10001 loja \
 && adduser -S -D -H -u 10001 -G loja loja \
 && install -d -o loja -g loja /dados

COPY --from=build /opt/venv /opt/venv
WORKDIR /app
COPY app/ ./app/
COPY static/ ./static/

USER loja
EXPOSE 8000

# /health e liveness puro (nao toca banco nem cache). Alpine nao tem curl:
# o proprio Python faz a requisicao, para 127.0.0.1 DENTRO do container.
HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=3 \
    CMD ["python", "-c", "import sys, urllib.request; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2).status == 200 else 1)"]

# Forma exec: o uvicorn e o PID 1 e recebe o SIGTERM do `docker stop`.
CMD ["uvicorn", "app:api", "--host", "0.0.0.0", "--port", "8000"]
