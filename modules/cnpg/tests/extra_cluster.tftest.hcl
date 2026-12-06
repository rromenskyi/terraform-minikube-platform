# Unit tests for a further cluster next to the main one (no second operator)
# and for copying only some databases. Plan-only, providers mocked.

mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "kubectl" {}

variables {
  enabled            = true
  namespace          = "platform"
  superuser_password = "test"
}

run "operator_installed_by_default" {
  command = plan

  assert {
    condition     = length(helm_release.operator) == 1 && length(helm_release.barman_plugin) == 1
    error_message = "The main cluster's instance installs the operator and the plugin."
  }
}

run "further_cluster_without_operator" {
  command = plan

  variables {
    name             = "pg-tank"
    install_operator = false
    storage_class    = "linstor-tank-local"
  }

  assert {
    condition     = length(helm_release.operator) == 0 && length(helm_release.barman_plugin) == 0
    error_message = "install_operator = false must not install a second operator or plugin."
  }

  assert {
    condition     = yamldecode(kubectl_manifest.cluster["enabled"].yaml_body).spec.storage.storageClass == "linstor-tank-local"
    error_message = "The cluster must still be created, on storage_class."
  }
}

run "sync_only_listed_databases" {
  command = plan

  variables {
    name = "pg-tank"
    sync = {
      source_host   = "postgres.platform.svc.cluster.local"
      source_secret = "postgres-superuser"
      run           = "r1"
      databases     = ["news_event_engine", "other"]
      timeout       = "2h"
    }
  }

  assert {
    condition     = one([for e in kubernetes_job_v1.sync["r1"].spec[0].template[0].spec[0].container[0].env : e.value if e.name == "DATABASES"]) == "news_event_engine other"
    error_message = "The Job must get the listed databases in DATABASES."
  }

  assert {
    condition     = kubernetes_job_v1.sync["r1"].timeouts.create == "2h"
    error_message = "sync.timeout must set the Job's create timeout."
  }
}

run "sync_rejects_bad_database_name" {
  command = plan

  variables {
    sync = {
      source_host   = "h"
      source_secret = "s"
      databases     = ["bad name; drop"]
    }
  }

  expect_failures = [var.sync]
}

run "sync_drop_listed_databases" {
  command = plan

  variables {
    name = "pg-tank"
    sync = {
      source_host   = "postgres.platform.svc.cluster.local"
      source_secret = "postgres-superuser"
      run           = "d1"
      mode          = "drop"
      databases     = ["news_event_engine"]
    }
  }

  assert {
    condition     = one([for e in kubernetes_job_v1.sync["d1"].spec[0].template[0].spec[0].container[0].env : e.value if e.name == "MODE"]) == "drop"
    error_message = "mode drop must reach the Job."
  }
}

run "sync_drop_needs_databases" {
  command = plan

  variables {
    sync = {
      source_host   = "h"
      source_secret = "s"
      mode          = "drop"
    }
  }

  expect_failures = [var.sync]
}

run "sync_rejects_duplicate_databases" {
  command = plan

  variables {
    sync = {
      source_host   = "h"
      source_secret = "s"
      mode          = "drop"
      databases     = ["a", "a", "b"]
    }
  }

  expect_failures = [var.sync]
}
