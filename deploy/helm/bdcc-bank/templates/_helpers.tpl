{{- define "bdcc.spread" -}}
topologySpreadConstraints:
  - maxSkew: 1
    topologyKey: oci.oraclecloud.com/fault-domain
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels: { app: {{ . }} }
  - maxSkew: 1
    topologyKey: kubernetes.io/hostname
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels: { app: {{ . }} }
{{- end -}}

{{- define "bdcc.secretEnv" -}}
- name: {{ .name }}
  valueFrom:
    secretKeyRef: { name: bdcc-secrets, key: {{ .key }} }
{{- end -}}

{{- define "bdcc.obsSecretEnv" -}}
- name: {{ .name }}
  valueFrom:
    secretKeyRef: { name: observability-secrets, key: {{ .key }} }
{{- end -}}
