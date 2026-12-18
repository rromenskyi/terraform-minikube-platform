variable "enabled" {
  description = "Whether to deploy Argo CD. False collapses every resource — single-node clusters that don't need GitOps stay clean."
  type        = bool
  default     = false
}

variable "namespace" {
  description = "Namespace Argo CD lives in. Created by the chart's `create_namespace = true` so the operator doesn't have to declare it elsewhere."
  type        = string
  default     = "argocd"
}

variable "version_pin" {
  description = "Helm chart version for argo/argo-cd. Pinned so an upstream re-tag doesn't silently change behavior across applies. Bump deliberately when a new chart fixes a CVE or ships a desired feature."
  type        = string
  default     = "10.20.12"
}

variable "hostname" {
  description = "Public hostname Argo CD answers on. Embedded as `server.config.url` so generated redirect URIs and webhook callbacks resolve back to the public face."
  type        = string
}

variable "oidc_issuer" {
  description = "OIDC issuer URL. When set together with `oidc_client_id` and `oidc_client_secret`, the chart renders a direct `oidc.config` and the UI gets a `Sign in with OIDC` button. Empty inputs disable the integration; only the chart-generated local admin remains."
  type        = string
  default     = ""
}

variable "oidc_client_id" {
  description = "Client ID for the OIDC application Argo CD uses. Caller is responsible for creating the application in Zitadel and propagating the value here."
  type        = string
  default     = ""
}

variable "oidc_client_secret" {
  description = "Client secret for the OIDC application Argo CD uses. Sensitive — the value lands in a Helm-managed Secret inside the cluster."
  type        = string
  default     = ""
  sensitive   = true
}

variable "oidc_admin_groups" {
  description = "Group / role claims granted Argo CD's `role:admin` policy. Anyone whose ID token carries one of these claims gets full read/write across every Application/AppProject. Empty list = OIDC users have no permissions until the operator hand-edits the in-cluster ConfigMap."
  type        = list(string)
  default     = []
}

variable "node_selector" {
  description = "Node-selector applied to every Argo CD pod the chart creates (server, repo-server, application-controller, redis). Empty = scheduler picks. Set on multi-node clusters where a specific tier should host the GitOps controller."
  type        = map(string)
  default     = {}
}

variable "tolerations" {
  description = "Taints every Argo CD pod tolerates. Empty list = pods cannot land on any tainted node."
  type = list(object({
    key                = optional(string)
    operator           = optional(string)
    value              = optional(string)
    effect             = optional(string)
    toleration_seconds = optional(string)
  }))
  default = []
}

variable "controller_resources" {
  description = "Resources for the Argo CD application-controller, in the chart's `controller.resources` shape. The chart sets none, so by default the scheduler treats the controller (which caches every managed object in memory) as free. Empty map keeps the chart default."
  type        = any
  default     = {}
  nullable    = false
}

variable "built_from_apps" {
  description = "Argo CD Applications whose image-bump commits carry a `built-from=<sha>` trailer. For these the deploy notification resolves and shows the source commit, and it fires only for bump commits that carry the trailer. Empty = every app notifies with its own sync revision."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "platform_apps" {
  description = "Platform-owned Argo CD Applications (`repo_url`, `namespace`). They get the `platform` AppProject, limited to these repositories and namespaces; the `default` project is emptied."
  type = list(object({
    repo_url  = string
    namespace = string
  }))
  default  = []
  nullable = false
}

variable "slack_notifications_vault_path" {
  description = "KV-v2 path (mount `secret`) holding the Slack incoming-webhook URL under key `slack-webhook`, e.g. `platform/slack/argocd-notifications`. Set → deploy notifications go to Slack and VSO syncs `argocd-notifications-secret` from this path (needs Vault + VSO). Empty → no Slack notifier; the chart's notifications defaults apply."
  type        = string
  default     = ""
}

variable "preferred_node_affinity" {
  description = "Soft node preference, node label key => values (`preferredDuringScheduling`, operator In, weight 100): the pod goes to such a node when one fits and anywhere allowed otherwise. E.g. a node-pool label (ADR 0020 in the operator's config). Empty = none."
  type        = map(list(string))
  default     = {}
  nullable    = false
}
