# Cluster nameservers, v4: Unbound fed by the om daemons

Requires OpenSVC v3.0.0-rc73 or later: the om daemons serve the zones, and
the template reads the zone with the `{dnszone}` reference.

Each node runs Unbound, from the
[forge.opensvc.com/opensvc/unbound](https://forge.opensvc.com/opensvc/container-unbound)
image, unprivileged, as the secondary of the cluster zone
and of the reverse zones of the cluster networks, transferred from the om
daemon of the node, which notifies it at each change. Unbound keeps its copy
while the daemon is down, up to the expiry the zone says, so a restart or an
upgrade of the daemons, all at once included, does not stop the resolution.

## Settings

The `env` section of the service:

* `port`: the port Unbound answers on, at the addresses of `cluster.dns`, 53
  by default.
* `primary`: the om daemon of the node, as `<addr>@<port>`, its
  `listener.dns_addr` and `listener.dns_port`, `127.0.0.1@953` by default.
* `image`: the Unbound image, by tag and digest: a tag can be pushed again,
  a digest can not.

Unbound runs as the uid of `listener.dns_uid`, the cluster configuration
setting it, the user the om daemons serve the zones to beside root, and with
the group of the same id: 64953 by default, the `opensvc-dns` user of the
image. An image running Unbound as another user needs its uid there.

The om daemons notify Unbound of each change on `listener.dns_notify_port`,
53 by default: a `port` of another value needs the same value there.

Unbound runs in the host network namespace, unprivileged, with the
`NET_BIND_SERVICE` capability alone, the only container of the service, on
a read-only root filesystem, within 256MiB of memory and 64 processes,
confined by the profile of the engine: SELinux, the mounts of the tmpfs
relabelled for the container alone, or AppArmor. It
answers nothing to an address it does not allow, so a spoofed query
reflects nothing, and drops the queries of a client past 1000 a second. Its
configuration and the copies of the zones live in a tmpfs of the service, at
`/srv/{fqdn}`: a copy lives as long as the service runs on the node, through
restarts and upgrades of the om daemon.

## Trust

Unbound takes the zones from whoever answers on the port of the om daemon,
`127.0.0.1@953` by default. While the daemon is down, a process binding that
port serves Unbound zones of its own, until the daemon, back, gives every
zone a serial past theirs. Only root may bind a port below 1024, a process
root gives the `NET_BIND_SERVICE` capability, and a container in the host
network namespace, which needs the root grant: they are trusted with the DNS
of the node, as with the rest of it, and could as well take the port 53 of
Unbound while it restarts. Keep `net.ipv4.ip_unprivileged_port_start` above
the port of the daemon: the daemon says in the `primary_error` of its dns
status when it is not.

Only root and the user of `listener.dns_uid` may transfer the zones from the
daemon: they list every name and address of the cluster.

## Configuration

The keys of the `system/cfg/dns` cfg, installed in the tmpfs at each start:

* `unbound.conf`: the settings common to every cluster, installed as it is,
  at `/srv/{fqdn}/etc/unbound.conf`.
* `unbound.d/cluster.conf`: a template om renders from the cluster data, as
  the node evaluates it, at `/srv/{fqdn}/etc/unbound.d/cluster.conf`: the
  addresses of `cluster.dns` Unbound listens on and answers, the cluster
  networks it answers, the cluster zone and the reverse zones of the
  networks it transfers.

Unbound reads every `unbound.d/*.conf` file: a setting of your own, as the
forwarders of the names outside the cluster, goes in a key of yours, as
`unbound.d/forward.conf`, which the templates of this generation leave alone:

```
om system/cfg/dns key add --name unbound.d/forward.conf --value 'forward-zone:
  name: "."
  forward-addr: 192.0.2.53
'
om system/svc/dns restart
```

A key of `unbound.d` is a template too: write a `{{` of the Unbound syntax
as `{{"{{"}}`.

## Deploy

```
om system/cfg/dns create
om system/cfg/dns key add --name unbound.conf --from https://raw.githubusercontent.com/opensvc/opensvc_templates/main/dns/v4/unbound.conf
om system/cfg/dns key add --name unbound.d/cluster.conf --from https://raw.githubusercontent.com/opensvc/opensvc_templates/main/dns/v4/cluster.conf.template
om system/svc/dns deploy --config https://raw.githubusercontent.com/opensvc/opensvc_templates/main/dns/v4/dns.conf
```
