FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=8000

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
# CVE plantada para a primeira execução da Atividade 8. O --no-deps evita
# conflito com as ferramentas de teste sem esconder o pacote do Trivy.
RUN pip install --no-cache-dir --no-deps "requests==2.19.1"
COPY app ./app
COPY static ./static

RUN useradd --create-home --uid 10001 appuser && chown -R appuser:appuser /app
USER appuser

EXPOSE 8000
HEALTHCHECK --interval=10s --timeout=3s --retries=5 CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health')"
CMD ["uvicorn", "app:api", "--host", "0.0.0.0", "--port", "8000"]
