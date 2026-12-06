# Unit tests for the inline/async write switch. Plan-only, providers mocked.

mock_provider "kubernetes" {}
mock_provider "kubectl" {}

variables {
  enabled          = true
  storage_class    = "replicated"
  load_balancer_ip = "10.0.0.77"
  address_pool     = "lan"
  node_hostnames   = ["n1"]
  allowed_networks = ["10.0.0.0/24"]
  users            = { alice = { uid = 1000 } }
  shares           = [{ name = "data" }]
}

run "inline_writes_by_default" {
  command = plan

  assert {
    condition     = strcontains(local.samba_env.SAMBA_GLOBAL_STANZA, "aio write size = 0")
    error_message = "Writes stay inline unless async_writes is set."
  }
}

run "async_writes" {
  command = plan

  variables {
    async_writes = true
  }

  assert {
    condition     = !strcontains(local.samba_env.SAMBA_GLOBAL_STANZA, "aio write size")
    error_message = "async_writes = true must leave Samba's default (async) writes."
  }
}
