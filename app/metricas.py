"""Metricas RED (Rate, Errors, Duration) no formato do Prometheus.

    http_requests_total{method, route, status}       Rate e Errors (status=~"5..")
    http_request_duration_seconds{method, route}     Duration (histograma -> p50/p95/p99)
    http_requests_in_progress                        sinal de saturacao do processo
    ufla_shop_build_info{versao}                     qual versao esta respondendo

``route`` e o MOLDE da rota (``/api/produtos/{produto_id}``), nunca a URL crua:
um rotulo por id de produto ou de carrinho explodiria a cardinalidade das series.
URL que nao casa com rota nenhuma vira ``nao_mapeada``.

A propria ``/metrics`` nao e contada: o scrape do Prometheus a cada 15 s
inflaria o trafego e diluiria a taxa de erro.
"""

from __future__ import annotations

import time

from fastapi import FastAPI, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Gauge, Histogram, generate_latest
from starlette.routing import Match

from app import config

REQUISICOES = Counter(
    "http_requests_total",
    "Requisicoes HTTP atendidas, por rota e status (Rate e Errors do RED).",
    ["method", "route", "status"],
)
DURACAO = Histogram(
    "http_request_duration_seconds",
    "Tempo ate a resposta, por rota (Duration do RED).",
    ["method", "route"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0),
)
EM_ANDAMENTO = Gauge(
    "http_requests_in_progress",
    "Requisicoes sendo atendidas neste instante (saturacao).",
)
BUILD = Gauge("ufla_shop_build_info", "Versao da aplicacao em execucao.", ["versao"])


def rota_de(request: Request) -> str:
    """Devolve o molde da rota que atendeu a requisicao."""
    rota = request.scope.get("route")
    if rota is not None and getattr(rota, "path", None):
        return rota.path
    for candidata in request.app.router.routes:
        casou, _ = candidata.matches(request.scope)
        if casou == Match.FULL:
            return getattr(candidata, "path", None) or "nao_mapeada"
    return "nao_mapeada"


def instrumentar(api: FastAPI) -> None:
    """Liga o middleware que mede cada requisicao e publica GET /metrics."""
    BUILD.labels(config.VERSAO).set(1)

    @api.middleware("http")
    async def medir(request: Request, call_next):
        if request.url.path == "/metrics":
            return await call_next(request)
        inicio = time.perf_counter()
        status = 500  # se a rota estourar sem resposta, conta como erro
        EM_ANDAMENTO.inc()
        try:
            resposta = await call_next(request)
            status = resposta.status_code
            return resposta
        finally:
            rota = rota_de(request)
            DURACAO.labels(request.method, rota).observe(time.perf_counter() - inicio)
            REQUISICOES.labels(request.method, rota, str(status)).inc()
            EM_ANDAMENTO.dec()

    @api.get("/metrics", include_in_schema=False)
    def metricas() -> Response:
        return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)
