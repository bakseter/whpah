resource "talos_image_factory_schematic" "talos" {
  schematic = yamlencode({
    customization = {
      systemExtensions = {
        officialExtensions = []
      }
    }
  })
}

data "talos_image_factory_urls" "arm64" {
  talos_version = var.talos_version
  schematic_id  = talos_image_factory_schematic.talos.id
  platform      = "hcloud"
  architecture  = "arm64"
}

resource "imager_image" "talos_arm64" {
  image_url    = data.talos_image_factory_urls.arm64.urls.disk_image
  architecture = "arm"
  location     = var.location
  server_type  = var.control_plane_server_type
  description  = "whpah Talos ${var.talos_version} arm64"

  labels = {
    version = replace(var.talos_version, ".", "-")
  }

  lifecycle {
    prevent_destroy = true
  }

  timeouts {
    create = "20m"
  }
}
