# Plan-only checks of the deployment. Mock providers mean this needs no GCP or
# Cloudflare credentials and creates nothing.

mock_provider "google" {}

mock_provider "cloudflare" {
  mock_data "cloudflare_zone" {
    defaults = {
      id = "zone-test"
    }
  }
}

variables {
  project_id             = "samplecode3"
  region                 = "us-east1"
  domain                 = "sample3.francojim.com"
  docker_image           = "ghcr.io/francojim/sample_code_3:test"
  cloud_run_service_name = "sample-code-3-web"
  name_prefix            = "sample3"
  cloudflare_api_token   = "test-token"
  manage_cloudflare_dns  = false
}

run "edge_path_is_locked_down" {
  command = plan

  assert {
    condition     = google_cloud_run_v2_service.web.ingress == "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER"
    error_message = "Cloud Run must accept traffic only from the external load balancer."
  }

  assert {
    condition     = google_cloud_run_v2_service.web.template[0].containers[0].ports[0].container_port == 8080
    error_message = "The container must listen on 8080, matching the image."
  }

  assert {
    condition     = google_cloud_run_v2_service.web.template[0].containers[0].image == var.docker_image
    error_message = "Cloud Run must deploy the configured image."
  }

  assert {
    condition     = google_cloud_run_v2_service_iam_member.invoker.role == "roles/run.invoker" && google_cloud_run_v2_service_iam_member.invoker.member == "allUsers"
    error_message = "The load balancer invokes Cloud Run anonymously."
  }

  assert {
    condition = anytrue([
      for rule in google_compute_security_policy.geo.rule :
      rule.action == "allow" && length(rule.match) > 0 && length(rule.match[0].expr) > 0 && strcontains(rule.match[0].expr[0].expression, "'US'") && strcontains(rule.match[0].expr[0].expression, "'DE'")
    ])
    error_message = "Cloud Armor must allow the configured regions, including US and DE."
  }

  assert {
    condition = anytrue([
      for rule in google_compute_security_policy.geo.rule :
      rule.action == "deny(403)" && length(rule.match) > 0 && length(rule.match[0].config) > 0 && contains(rule.match[0].config[0].src_ip_ranges, "*")
    ])
    error_message = "Cloud Armor must deny every other source with 403."
  }

  assert {
    condition     = google_compute_url_map.redirect_http.default_url_redirect[0].https_redirect && google_compute_url_map.redirect_http.default_url_redirect[0].redirect_response_code == "MOVED_PERMANENTLY_DEFAULT"
    error_message = "HTTP must redirect permanently to HTTPS."
  }

  assert {
    condition     = google_compute_global_forwarding_rule.https.port_range == "443" && google_compute_global_forwarding_rule.http.port_range == "80"
    error_message = "The load balancer must listen on 443 and 80."
  }

  assert {
    condition     = google_certificate_manager_certificate.managed.managed[0].domains[0] == var.domain && google_certificate_manager_certificate_map_entry.primary.hostname == var.domain
    error_message = "The managed certificate and map entry must match the public domain."
  }

  assert {
    condition     = length(cloudflare_dns_record.gcp_lb_ipv4) == 0
    error_message = "Cloudflare DNS stays off unless manage_cloudflare_dns is true."
  }
}

run "cloudflare_dns_points_at_the_load_balancer" {
  command = plan

  variables {
    manage_cloudflare_dns = true
  }

  assert {
    condition     = length(cloudflare_dns_record.gcp_lb_ipv4) == 1
    error_message = "Enabling Cloudflare DNS must create one A record."
  }

  assert {
    condition     = cloudflare_dns_record.gcp_lb_ipv4[0].type == "A" && cloudflare_dns_record.gcp_lb_ipv4[0].name == "sample3" && cloudflare_dns_record.gcp_lb_ipv4[0].proxied == false
    error_message = "The DNS record must be an unproxied A record for the sample3 hostname."
  }
}
