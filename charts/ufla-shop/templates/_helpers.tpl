{{/* Rotulos comuns. app.kubernetes.io/instance fica com o ArgoCD (rastreamento). */}}
{{- define "ufla.labels" -}}
app.kubernetes.io/name: ufla-shop
app.kubernetes.io/part-of: ufla-devops-shop
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
ambiente: {{ .Values.ambiente }}
{{- end -}}
