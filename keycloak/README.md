# keycloak

| Minimum OpenSVC version | Minimum grant to deploy |
| --- | --- |
| v3.0.1 | admin of the namespace |

A step by step tutorial: you will run [Keycloak](https://www.keycloak.org),
an identity and access management server, on your OpenSVC cluster, with its
database. Your applications delegate the sign in of their users to it, with
OpenID Connect or SAML, and you manage the users, their groups and their
roles in one place, or federate them from an LDAP directory or another
identity provider.

Keycloak moves from node to node with its database: when it moves, your
users and your applications connect again to the same name and find the same
realms, the same users, the same sessions.

## What you need

* An OpenSVC v3 cluster, v3.0.1 or later on every node, with docker or
  podman on the nodes, and the cluster dns (`system/svc/dns`).
* The `om` command, on a node of the cluster. The commands of this tutorial
  run as root there (`sudo om ...`), or as the admin of the namespace, with
  `om` or `ox` from your workstation.
* A cluster network your users can reach, to take the address of the
  service from. This tutorial takes `default`, which a cluster always has:
  its addresses are reached from the node running the service only, right
  for a test. For users out of the cluster, take a network they are routed
  to, or put a reverse proxy in front of keycloak, see
  [Behind a reverse proxy](#behind-a-reverse-proxy).
* A volume pool shared between the nodes, a `drbd` one for example, for the
  database to follow keycloak from node to node. `sudo om pool ls` lists the
  pools: a shared one has `shared` in its capabilities.
* The nodes reach `quay.io`, `docker.io` and `ghcr.io`, for the images.

## How it works

Two objects, in a namespace of your choice, `demo` in this tutorial, both
named `keycloak`:

* `demo/svc/keycloak`, the service, running a pod with an address taken
  from the cluster network, `keycloak.demo.svc.<clustername>`, its
  containers named after the order they start in:
  * `container#0pod`, the pod: it holds the address, `ip#1`;
  * `container#1db`, the postgres database, only listening inside the pod;
  * `container#2keycloak`, keycloak, on port 8080 for the web, the admin
    console and the OpenID Connect and SAML endpoints, and port 9000 for
    its health and metrics;
  * `container#3ready`, run once at each start: it waits for keycloak to be
    ready, so a start or a move of the service ends with keycloak answering;
  * `task#dump`, run on demand or on a schedule: a dump of the database;
  * `volume#1`, shared between the nodes, following keycloak: the database
    and its dumps.
* `demo/sec/keycloak`, a secret: the password of the database, and the one
  of the admin account. The service makes them when it is first deployed.

```
  pod, ip#1: keycloak.demo.svc.<clustername>
  +------------------------------------------+
  | 0pod       pause                         |
  | 1db        postgres  127.0.0.1:5432      |
  | 2keycloak  :8080 http   :9000 health <--- 3ready, one shot
  +------------------------------------------+
  volume keycloak-data: /db /dumps           task#dump: pg_dump
```

The volume, `demo/vol/keycloak-data`, keeps:

```
/db/      the database: the realms, the users, the clients, the sessions
/dumps/   the dumps of the database, made by task#dump
```

Keycloak itself keeps nothing on disk: everything it knows is in the
database.

## Deploy

### 1. Deploy the service

```
sudo om demo/svc/keycloak deploy --config https://raw.githubusercontent.com/opensvc/opensvc_templates/main/keycloak/keycloak.conf \
    --env network=default \
    --kw volume#1.size=2g \
    --wait
```

* `network`: the cluster network the address of the pod is taken from.
* `volume#1.size`: the room for the database and its dumps. A new database
  takes about 70 MB, a dump of it 250 KB: both grow with the users and their
  sessions.
  The volume is taken from a shared pool of the cluster: add
  `--kw volume#1.pool=<pool>` to choose which, when there are several.

The first start pulls the images, and keycloak makes its database: count a
minute or two. Check it is up, and read the address, on the `ip#1` line:

```
sudo om demo/svc/keycloak instance status -r
```

```
demo/svc/keycloak                      up
└ instances
  ├ node2                              down  idle
  └ node1                              up    idle started
    └ resources
      ├ ip#1                 ...../..  up    netns default 10.22.58.205/16 in container#0pod
      ├ volume#1             ........  up    keycloak-data
      ├ container#0pod       ...../..  up    docker ghcr.io/opensvc/pause
      ├ container#1db        ...../.3  up    docker docker.io/library/postgres:18.7-alpine
      ├ container#2keycloak  ...../.3  up    docker quay.io/keycloak/keycloak:26.8.3
      ├ container#3ready     ...../..  n/a   docker quay.io/keycloak/keycloak:26.8.3
      │                                      status disabled
      └ task#dump            ...../..  n/a   docker
```

Keycloak runs on one node, `node1`, the other node standing by.
`container#3ready` has done its job and is gone, and `task#dump` runs on
demand only: `n/a` is their normal state.

### 2. Sign in to the admin console

Keycloak answers on `http://keycloak.demo.svc.<clustername>:8080/`, the
address of `ip#1`. Your users resolve this name with the cluster dns; from a
node, without it, use the address. Open the admin console there, and sign in
as `keycloak-admin`, with the password the service made:

```
sudo om demo/sec/keycloak key decode --name adminpassword
```

Keycloak calls this account temporary, and says so in a banner: in the
`master` realm, make an admin account of your own, give it the `admin` role,
sign in with it, then remove `keycloak-admin`. Keycloak makes this account
at its first start only, as it makes the `master` realm: if you lose the
password of every admin, see [Lost the admin](#lost-the-admin).

The admin console works over http because the address is a private one: on
a public address, keycloak asks for https, see
[Behind a reverse proxy](#behind-a-reverse-proxy).

### 3. Make a realm for your applications

Keep the `master` realm for the admins of keycloak. In the admin console,
make a realm, `demo`, and in it:

* a user, in `Users`, with a password, in its `Credentials` tab;
* a client for your application, in `Clients`, of type `OpenID Connect`,
  with the address of the application in `Valid redirect URIs`.

Your application finds everything it needs at
`http://keycloak.demo.svc.<clustername>:8080/realms/demo/.well-known/openid-configuration`.
Each realm has an account console of its own, where its users manage their
password and their sessions:
`http://keycloak.demo.svc.<clustername>:8080/realms/demo/account`.

### 4. Move keycloak to the other node

Move it, as a failure of its node would:

```
sudo om demo/svc/keycloak switch --to <the other node> --wait
```

Connect again: the same name, the same realms, the same users. The pod takes
its address again on the other node, and the name follows it.

## Behind a reverse proxy

For your users on the internet, put keycloak behind a reverse proxy
terminating https, the cluster ingress gateway for example. Tell keycloak
the address your users use, and to trust the `X-Forwarded-*` headers of the
proxy:

```
sudo om demo/svc/keycloak config update \
    --set env.url=https://sso.example.com \
    --set env.options=--proxy-headers=xforwarded
sudo om demo/svc/keycloak restart --rid container#2keycloak,container#3ready --wait
```

`env.url` is the address keycloak writes in its tokens and its redirects:
change it before your applications use keycloak, they check it. Set
`env.options` only when the proxy is the only way to keycloak, port 8080:
otherwise, anyone can send these headers. `forwarded` is the other value,
for a proxy sending the `Forwarded` header. Proxy port 8080, never port
9000, the health and the metrics. `env.options` takes any other option of
`kc.sh start`, see the [keycloak documentation](https://www.keycloak.org/server/all-config).

## Day to day

### See what happens

The logs of each container, on the node the service runs on (`-f` to follow
them):

```
sudo om demo/svc/keycloak container logs 2keycloak
sudo om demo/svc/keycloak container logs 1db
```

### Restart keycloak

```
sudo om demo/svc/keycloak restart --rid container#2keycloak,container#3ready --wait
```

### Back up

Take a dump of the database, while keycloak runs:

```
sudo om demo/svc/keycloak task run dump --wait
```

The dump is in `/dumps` of the volume, on the node running the service, in
the custom format of `pg_restore`:

```
sudo ls -l /srv/keycloak-data.demo.vol.<clustername>/dumps
```

Take one every night, between 2 and 3:

```
sudo om demo/svc/keycloak config update --set env.dump_schedule=02:00-03:00
```

Copy the dumps out of the cluster, and remove the old ones: the volume
keeps them all.

### Lost the admin

When no admin of the `master` realm can sign in, make the temporary admin
again, with the password of the sec, from a shell in the keycloak container:

```
sudo om demo/svc/keycloak container enter 2keycloak
/opt/keycloak/bin/kc.sh bootstrap-admin user --username:env KC_BOOTSTRAP_ADMIN_USERNAME \
    --password:env KC_BOOTSTRAP_ADMIN_PASSWORD --http-management-port=9001
exit
```

The command runs a second keycloak beside the running one, the time to make
the account: `--http-management-port` keeps it off the port of the first.

### Upgrade keycloak

Read the [upgrading guide](https://www.keycloak.org/docs/latest/upgrading/)
first, and take a dump: keycloak updates its database as it starts, and does
not go back. Then set the image, and restart keycloak:

```
sudo om demo/svc/keycloak task run dump --wait
sudo om demo/svc/keycloak config update --set env.keycloak_image=quay.io/keycloak/keycloak:<version>
sudo om demo/svc/keycloak restart --rid container#2keycloak,container#3ready --wait
```

The image of the database is `env.db_image`. A new major version of postgres
needs a dump and a restore of the database: do not change it in place.
Keycloak lists the versions of postgres it supports in its
[database guide](https://www.keycloak.org/server/db).

## Remove the service

```
sudo om demo/svc/keycloak purge --wait
```

`purge` removes the service, and leaves its volume, `demo/vol/keycloak-data`,
with the database and its dumps, and the sec: deploy again, and keycloak is
back as it was. When you need them no more, remove them too:

```
sudo om demo/vol/keycloak-data purge --wait
sudo om demo/sec/keycloak delete
```
