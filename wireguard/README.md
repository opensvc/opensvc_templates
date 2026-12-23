# WireGuard tunnel

| Minimum OpenSVC version | Minimum grant to deploy |
| --- | --- |
| v3.0.2 | root |

A step by step tutorial: you will connect two machines with a
[WireGuard](https://www.wireguard.com) tunnel, each end run by an OpenSVC
service. Starting the service sets the tunnel up, stopping it cuts it, and
its status shows the address, the remote, the last handshake and the traffic.

The two ends run the same template: only their configuration differs. The
other end of your tunnel can also be a machine without OpenSVC, a router or a
VPN provider: then deploy only the end you need.

## What you need

* An OpenSVC v3 agent, v3.0.2 or later, on the two nodes, in the same cluster
  or not. In this tutorial `node1` is the server and `node2` the client.
* The `om` command, run as root (`sudo om ...`): the service configures the
  network of its node.
* The WireGuard tools on both nodes. This tutorial was tested on Ubuntu 26.04:

  ```
  sudo apt install wireguard-tools
  ```

* The client reaches a UDP port of the server, 51820 here: open it in the
  firewall of the server.
* A network for the tunnel, used nowhere else: this tutorial takes
  `10.99.0.0/24`, `10.99.0.1` for the server and `10.99.0.2` for the client.

## How it works

At each end, three objects of the same name, in a namespace of your choice,
`demo` in this tutorial. For the server, `vpn-server`:

* `demo/sec/vpn-server`, a secret: the `wg0.conf` key is the configuration of
  the tunnel, with its private key, in the format of `wg-quick`. The name of
  the key names the interface, `wg0`;
* `demo/cfg/vpn-server`, a configmap: the `wg.sh` key is the script starting,
  stopping and checking the tunnel, [wg.sh](wg.sh). The service adds it when it
  is first deployed, from this repository;
* `demo/svc/vpn-server`, the service, made from
  [wireguard.conf](wireguard.conf):
  * `volume#cfg`, a small volume in memory, where the keys are installed;
  * `app#wg`, the tunnel.

The service has a single instance, on the node you deploy it from: it does not
move to another node. The agent starts it at the boot of the node.

```
       node2                                 node1
  demo/svc/vpn-client                   demo/svc/vpn-server
  wg0  10.99.0.2  ---- udp 51820 ---->  wg0  10.99.0.1
```

## Deploy

### 1. Make the keys

Each end has a private key, which never leaves its node, and a public key,
which you give to the other end.

On the server, `node1`:

```
umask 077
wg genkey > server.key
wg pubkey < server.key
```

On the client, `node2`:

```
umask 077
wg genkey > client.key
wg pubkey < client.key
```

Note the two public keys printed.

### 2. Deploy the server

On `node1`, write `server.conf`, with the public key of the client:

```
cat > server.conf <<END
[Interface]
Address = 10.99.0.1/24
ListenPort = 51820
PrivateKey = $(cat server.key)

[Peer]
PublicKey = <public key of the client>
AllowedIPs = 10.99.0.2/32
END
```

Store it in the secret, as `wg0.conf`, and remove the files:

```
sudo om demo/sec/vpn-server create
sudo om demo/sec/vpn-server key add --name wg0.conf --from server.conf
rm server.conf server.key
```

Then deploy the service, on this node:

```
sudo om demo/svc/vpn-server deploy --config https://raw.githubusercontent.com/opensvc/opensvc_templates/main/wireguard/wireguard.conf \
    --wait
```

### 3. Deploy the client

On `node2`, write `client.conf`, with the public key and the address of the
server:

```
cat > client.conf <<END
[Interface]
Address = 10.99.0.2/32
PrivateKey = $(cat client.key)

[Peer]
PublicKey = <public key of the server>
Endpoint = <address of the server>:51820
AllowedIPs = 10.99.0.1/32
PersistentKeepalive = 25
END
```

* `AllowedIPs`: what the client reaches through the tunnel, here the server
  only.
* `PersistentKeepalive`: keeps the tunnel open through the firewalls and the
  NATs, and lets the status tell a server which answers no more.

Store it in the secret, and remove the files:

```
sudo om demo/sec/vpn-client create
sudo om demo/sec/vpn-client key add --name wg0.conf --from client.conf
rm client.conf client.key
```

Then deploy the service, on this node, its status pinging the server through
the tunnel:

```
sudo om demo/svc/vpn-client deploy --config https://raw.githubusercontent.com/opensvc/opensvc_templates/main/wireguard/wireguard.conf \
    --env ping=10.99.0.1 \
    --wait
```

### 4. Check the tunnel

On the client:

```
sudo om demo/svc/vpn-client instance status -r
```

```
demo/svc/vpn-client           up
└ instances
  └ node2                     up  idle started
    └ resources
      ├ volume#cfg  ........  up  vpn-client-cfg
      └ app#wg      ...../.2  up  forking
                                  wg0 10.99.0.2/32, udp port 41659
                                  peer zfPdRW+o 10.36.0.12:51820, allowed 10.99.0.1/32, handshake 0s ago, rx 348B tx 436B
                                  ping 10.99.0.1 0.435 ms
```

`handshake 0s ago` says the two ends know each other, and `ping` that the
traffic goes through. On the server:

```
sudo om demo/svc/vpn-server instance status -r
```

```
demo/svc/vpn-server           up
└ instances
  └ node1                     up  idle started
    └ resources
      ├ volume#cfg  ........  up  vpn-server-cfg
      └ app#wg      ...../.2  up  forking
                                  wg0 10.99.0.1/24, udp port 51820
                                  peer inqgaEDR 10.36.0.11:41659, allowed 10.99.0.2/32, handshake 1s ago, rx 564B tx 476B
```

The status is refreshed every minute, or at once with `-r`.

### 5. Cut the tunnel

```
sudo om demo/svc/vpn-client stop --wait
```

The interface `wg0` is gone, and `10.99.0.1` is not reached any more. Set the
tunnel up again:

```
sudo om demo/svc/vpn-client start --wait
```

## What the status says

| Status | Meaning |
| --- | --- |
| up | the interface is there, and the remote answers |
| warn | the interface is there, but the ping fails, or the last handshake is too old |
| down, or n/a once stopped | no interface |

In warn or down, the agent sets the tunnel up again, twice at most. It also
resolves the name of the `Endpoint` again, which WireGuard does only once.
After that, WireGuard keeps trying on its own: the service is up again when
the remote is back.

A start with a remote which does not answer ends with `start failed`, the
interface left in place, and the service is up when the remote answers.

The handshake is only watched for a peer with a `PersistentKeepalive`: without
it, a silent tunnel makes none. So the server stays up with its clients away,
and shows how old the last handshake of each is.

## Options

In the `env` section of the service, given with `--env <option>=<value>` when
you deploy it:

| Option | Default | Meaning |
| --- | --- | --- |
| `ping` | none | an address to ping through the tunnel |
| `handshake_max` | `180` | the age, in seconds, over which a handshake is too old. WireGuard renews it every two minutes: do not go lower |

A change is used at the next status, without cutting the tunnel:

```
sudo om demo/svc/vpn-client config update --set env.ping=10.99.0.1
```

## Day to day

### Change the configuration of the tunnel

Edit the key, then restart the service, which cuts the tunnel for a moment:

```
sudo om demo/sec/vpn-server key edit --name wg0.conf
sudo om demo/svc/vpn-server restart --wait
```

### Add a client

Give the client a key pair and an address of its own, `10.99.0.3` for example,
and deploy it as the first one. On the server, add a `[Peer]` section to
`wg0.conf`, with its public key and `AllowedIPs = 10.99.0.3/32`, and restart
the service.

### Reach the network behind the server

For the client to reach a network of the server, `192.168.10.0/24` for
example:

* on the client, add it to the `[Peer]` section of `wg0.conf`, and restart the
  service, which adds the route:

  ```
  AllowedIPs = 10.99.0.1/32, 192.168.10.0/24
  ```

* on the server, let the node forward the traffic, and allow it in its
  firewall if it has one:

  ```
  echo net.ipv4.ip_forward=1 | sudo tee /etc/sysctl.d/90-wireguard.conf
  sudo sysctl -p /etc/sysctl.d/90-wireguard.conf
  ```

* on the machines of this network, or on their router, a route to
  `10.99.0.0/24` through the server, for their answers.

### Run several tunnels on a node

Deploy one service per tunnel, each with its sec, and another name for the
interface: a `wg1.conf` key makes `wg1`. Keep one `.conf` key per sec. To
rename the one of a service, stop the service first.

### See what happens

```
sudo om demo/svc/vpn-client logs
```

The public key, the remote, its allowed addresses and its traffic are also in
the information the agent keeps on the instance:

```
sudo om demo/svc/vpn-client instance info --refresh
```

## Good to know

On Ubuntu 26.04, apparmor only lets the WireGuard tools read
`/etc/wireguard`. `wg.sh` shows them the volume there, in a mount namespace of
their own: `/etc/wireguard` of the node is left as it is, and nothing is to
change in apparmor. For the same reason, the `PostUp` and `PreDown` commands
of `wg0.conf` may be refused, and `SaveConfig` is not supported.

## Remove the service

```
sudo om demo/svc/vpn-client purge --wait
sudo om demo/svc/vpn-server purge --wait
```

`purge` cuts the tunnel, and leaves the sec and the cfg: deploy again, and the
tunnel is back. When you need them no more, remove them too, with the keys and
the volume, empty now:

```
sudo om demo/vol/vpn-client-cfg purge --wait
sudo om demo/sec/vpn-client,demo/cfg/vpn-client delete
sudo om demo/vol/vpn-server-cfg purge --wait
sudo om demo/sec/vpn-server,demo/cfg/vpn-server delete
```
