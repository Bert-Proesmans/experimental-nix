{
  # The hourly build runs at boot too (missed runs are caught up), and it fails when the tree it builds does not build.
  # That says nothing about this host, and a reboot does not fix it: it is not a failed unit for the health checks.
  systemd.services.build-next.onFailure = [ "health-forget@%N.service" ];
}
