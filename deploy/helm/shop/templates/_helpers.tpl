{{/* Labels. Context: dict "root" $ "name" <workload name> */}}
{{- define "shop.selectorLabels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end }}

{{- define "shop.labels" -}}
{{ include "shop.selectorLabels" . }}
app.kubernetes.io/part-of: shop
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version }}
{{- end }}

{{/* Image reference. Context: dict "root" $ "repository" <name> */}}
{{- define "shop.image" -}}
{{ printf "%s/%s:%s" .root.Values.image.registry .repository .root.Values.image.tag }}
{{- end }}

{{/* valueFrom a key of the shared Secret. Context: dict "root" $ "key" <key> */}}
{{- define "shop.secretRef" -}}
valueFrom:
  secretKeyRef:
    name: {{ .root.Values.secrets.existingSecret }}
    key: {{ .key }}
{{- end }}

{{- define "shop.imagePullSecrets" -}}
{{- if .Values.imagePullSecrets }}
imagePullSecrets:
{{ toYaml .Values.imagePullSecrets | indent 2 }}
{{- end }}
{{- end }}

{{/* Environment of one backend service. Context: dict "root" $ "name" <key> "svc" <values> */}}
{{- define "shop.serviceEnv" -}}
{{- $root := .root -}}
{{- $svc := .svc -}}
{{- if $svc.needs.postgres }}
- name: PG_USER
  {{- include "shop.secretRef" (dict "root" $root "key" "postgres-user") | nindent 2 }}
- name: PG_PASSWORD
  {{- include "shop.secretRef" (dict "root" $root "key" "postgres-password") | nindent 2 }}
- name: DATABASE_URL
  value: {{ printf "%s://$(PG_USER):$(PG_PASSWORD)@%s:5432/%s" $svc.databaseScheme $root.Values.hosts.postgres $svc.database | quote }}
{{- end }}
{{- if $svc.needs.mysql }}
- name: MYSQL_HOST
  value: {{ $root.Values.hosts.mysql | quote }}
- name: MYSQL_DATABASE
  value: {{ $root.Values.hosts.mysqlDatabase | quote }}
- name: MYSQL_USER
  {{- include "shop.secretRef" (dict "root" $root "key" "mysql-user") | nindent 2 }}
- name: MYSQL_PASSWORD
  {{- include "shop.secretRef" (dict "root" $root "key" "mysql-password") | nindent 2 }}
{{- end }}
{{- if $svc.needs.redis }}
- name: REDIS_URL
  value: {{ printf "redis://%s:6379" $root.Values.hosts.redis | quote }}
{{- end }}
{{- if $svc.needs.rabbitmq }}
- name: RABBITMQ_USER
  {{- include "shop.secretRef" (dict "root" $root "key" "rabbitmq-user") | nindent 2 }}
- name: RABBITMQ_PASSWORD
  {{- include "shop.secretRef" (dict "root" $root "key" "rabbitmq-password") | nindent 2 }}
- name: RABBITMQ_URL
  value: {{ printf "amqp://$(RABBITMQ_USER):$(RABBITMQ_PASSWORD)@%s:5672/" $root.Values.hosts.rabbitmq | quote }}
{{- end }}
{{- if $svc.needs.productUrl }}
- name: PRODUCT_SERVICE_URL
  value: "http://product-service:3000"
{{- end }}
{{- if $svc.needs.smtp }}
- name: SMTP_URL
  value: {{ $root.Values.hosts.smtpUrl | quote }}
- name: MAIL_FROM
  value: {{ $root.Values.mailFrom | quote }}
{{- end }}
{{- if $svc.needs.adminBootstrap }}
- name: ADMIN_EMAIL
  {{- include "shop.secretRef" (dict "root" $root "key" "admin-email") | nindent 2 }}
- name: ADMIN_PASSWORD
  {{- include "shop.secretRef" (dict "root" $root "key" "admin-password") | nindent 2 }}
- name: COOKIE_SECURE
  value: {{ $root.Values.cookieSecure | quote }}
{{- end }}
{{- if $svc.needs.publicKey }}
- name: JWT_PUBLIC_KEY_PATH
  value: /run/keys/jwt_public.pem
{{- end }}
{{- if $svc.needs.privateKey }}
- name: JWT_PRIVATE_KEY_PATH
  value: /run/keys/jwt_private.pem
{{- end }}
{{- if eq $svc.runtime "python" }}
- name: ENVIRONMENT
  value: {{ $root.Values.environment | quote }}
{{- else }}
- name: NODE_ENV
  value: production
- name: PORT
  value: {{ $svc.port | quote }}
{{- end }}
{{- if $svc.extraEnv }}
{{ toYaml $svc.extraEnv }}
{{- end }}
{{- end }}

{{/* Volume projections for the JWT keys. Context: the service values */}}
{{- define "shop.keyItems" -}}
{{- if .needs.privateKey }}
- key: jwt_private.pem
  path: jwt_private.pem
{{- end }}
{{- if .needs.publicKey }}
- key: jwt_public.pem
  path: jwt_public.pem
{{- end }}
{{- end }}
