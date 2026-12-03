"""A API expoe as metricas RED que o Prometheus raspa."""


def _metricas(cliente) -> str:
    resp = cliente.get("/metrics")
    assert resp.status_code == 200
    assert resp.headers["content-type"].startswith("text/plain")
    return resp.text


def test_conta_sucesso_e_erro_por_rota_e_status(cliente):
    cliente.get("/api/produtos")
    cliente.get("/api/erro")
    texto = _metricas(cliente)
    assert 'http_requests_total{method="GET",route="/api/produtos",status="200"}' in texto
    assert 'http_requests_total{method="GET",route="/api/erro",status="500"}' in texto


def test_mede_a_duracao_em_histograma(cliente):
    cliente.get("/api/produtos")
    texto = _metricas(cliente)
    baldes = [linha for linha in texto.splitlines()
              if linha.startswith("http_request_duration_seconds_bucket{")]
    # a ordem dos rotulos na exposicao muda entre versoes do prometheus-client
    assert any('route="/api/produtos"' in b and 'le="0.005"' in b for b in baldes)
    assert 'http_request_duration_seconds_count{method="GET",route="/api/produtos"}' in texto


def test_usa_o_molde_da_rota_e_nao_a_url(cliente):
    cliente.get("/api/produtos/1")
    cliente.get("/api/produtos/999999")
    texto = _metricas(cliente)
    assert 'route="/api/produtos/{produto_id}"' in texto
    assert 'route="/api/produtos/999999"' not in texto


def test_url_desconhecida_nao_cria_serie_nova(cliente):
    cliente.get("/isto-nao-existe-123")
    texto = _metricas(cliente)
    assert 'http_requests_total{method="GET",route="nao_mapeada",status="404"}' in texto
    assert "isto-nao-existe" not in texto


def test_o_scrape_nao_conta_a_si_mesmo(cliente):
    _metricas(cliente)
    _metricas(cliente)
    assert 'route="/metrics"' not in _metricas(cliente)


def test_publica_versao_e_requisicoes_em_andamento(cliente):
    texto = _metricas(cliente)
    assert "ufla_shop_build_info{versao=" in texto
    assert "http_requests_in_progress" in texto
