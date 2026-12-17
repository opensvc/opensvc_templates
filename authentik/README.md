# authentik

| Minimum OpenSVC version | Minimum grant to deploy |
| --- | --- |
| v3.0.1 | admin of the namespace |

A step by step tutorial: you will run [authentik](https://goauthentik.io),
an identity provider, on your OpenSVC cluster, with its database. Your
applications delegate the sign in of their users to it, with OAuth2, OpenID
Connect or SAML, and you manage the users, their groups, their second
factors and the applications they reach in one place.

authentik moves from node to node with its database: when it moves, your
users and your applications connect again to the same name and find the same
accounts, the same applications, the same sessions.

## What you need

* An OpenSVC v3 cluster, v3.0.1 or later on every node, with docker on the
  nodes, and the cluster dns (`system/svc/dns`). authentik listens on the
  ports 80 and 443 as an unprivileged user: docker allows it in the network
  namespace of the pod, the node keeps its own rule.
* The `om` command, on a node of the cluster. The commands of this tutorial
  run as root there (`sudo om ...`), or as the admin of the namespace, with
  `om` or `ox` from your workstation.
* A cluster network your users can reach, to take the address of the
  service from. This tutorial takes `default`, which a cluster always has:
  its addresses are reached from the node running the service only, right
  for a test. For users out of the cluster, take a network they are routed
  to, or put a reverse proxy in front of authentik, see
  [Behind a reverse proxy](#behind-a-reverse-proxy).
* A volume pool shared between the nodes, a `drbd` one for example, for the
  database to follow authentik from node to node. `sudo om pool ls` lists
  the pools: a shared one has `shared` in its capabilities.
* The nodes reach `ghcr.io`, `docker.io` and `registry.k8s.io`, for the
  images.

## How it works

Two objects, in a namespace of your choice, `demo` in this tutorial, both
named `authentik`:

* `demo/svc/authentik`, the service, running a pod with an address taken
  from the cluster network, `authentik.demo.svc.<clustername>`, its
  containers named after the order they start in:
  * `container#0pod`, the pod: it holds the address, `ip#1`. Its image is
    the pause of kubernetes, maintained and signed by the kubernetes
    project, a static binary run as an unprivileged user;
  * `container#1db`, the postgres database, only listening inside the pod;
  * `container#2server`, the server of authentik: the web interface, the
    api, and the OAuth2, OpenID Connect and SAML endpoints, on port 80 for
    http and 443 for https;
  * `container#3worker`, the worker of authentik: the background tasks, the
    emails, the imports of certificates, the synchronizations. At its first
    start, it makes the admin account, `akadmin`;
  * `container#4ready`, run once at each start: it waits for the sign in
    page to answer, so a start or a move of the service ends with authentik
    ready for your users;
  * `task#dump`, run on demand or on a schedule: a dump of the database;
  * `volume#1`, shared between the nodes, following authentik.
* `demo/sec/authentik`, a secret: the password of the database, the secret
  key of authentik, which signs its cookies, and the password of `akadmin`.
  The service makes them when it is first deployed.

```
  pod, ip#1: authentik.demo.svc.<clustername>
  +-------------------------------------------------+
  | 0pod     pause                                  |
  | 1db      postgres  127.0.0.1:5432               |
  | 2server  :80 http  :443 https  :9300 metrics <--- 4ready, one shot
  | 3worker  background tasks, loopback only        |
  +-------------------------------------------------+
  volume authentik-data: /db /data /templates /certs /dumps
  task#dump: pg_dump
```

The volume, `demo/vol/authentik-data`, keeps:

```
/db/          the database: the users, the groups, the applications, the
              flows, the sessions
/data/        the files sent from the admin interface: icons, backgrounds
/templates/   your own email templates
/certs/       your own certificates, imported by the worker
/dumps/       the dumps of the database, made by task#dump
```

## Deploy

### 1. Deploy the service

```
sudo om demo/svc/authentik deploy --config https://raw.githubusercontent.com/opensvc/opensvc_templates/main/authentik/authentik.conf \
    --env network=default \
    --env admin_email=you@example.org \
    --kw volume#1.size=2g \
    --wait
```

* `network`: the cluster network the address of the pod is taken from.
* `url`, to add when your users reach authentik by another address, a
  reverse proxy for example: `--env url=https://sso.example.com`. authentik
  builds its links with it, in its emails first. It is read at the first
  start only: change it later in the admin interface, see
  [Behind a reverse proxy](#behind-a-reverse-proxy).
* `admin_email`: the email address of `akadmin`, for the recovery of its
  password. Give a valid one: authentik refuses an address it cannot
  validate, a domain ending with digits for example, and then makes no
  admin account. `root@example.com` when you leave it out.
* `volume#1.size`: the room for the database and its dumps. A new database
  takes about 90 MB, a dump of it 3.4 MB: both grow with the users, their
  sessions and their events. The volume is taken from a shared pool of the
  cluster: add `--kw volume#1.pool=<pool>` to choose which, when there are
  several.

The first start pulls the images, and authentik makes its database: count
two or three minutes. Check it is up, and read the address, on the `ip#1`
line:

```
sudo om demo/svc/authentik instance status -r
```

```
demo/svc/authentik                    up
└ instances
  ├ node2                             down  idle
  └ node1                             up    idle started
    └ resources
      ├ ip#1                ...../..  up    netns default 10.22.187.151/16 in container#0pod
      ├ volume#1            ........  up    authentik-data
      ├ container#0pod      ...../..  up    docker registry.k8s.io/pause:3.10.2
      ├ container#1db       ...../.3  up    docker docker.io/library/postgres:18.7-alpine
      ├ container#2server   ...../.3  up    docker ghcr.io/goauthentik/server:2026.11.0
      ├ container#3worker   ...../.3  up    docker ghcr.io/goauthentik/server:2026.11.0
      ├ container#4ready    ...../..  n/a   docker ghcr.io/goauthentik/server:2026.11.0
      └ task#dump           ...../..  n/a   docker
```

authentik runs on one node, `node1`, the other node standing by.
`container#4ready` has done its job and is gone, and `task#dump` runs on
demand only: `n/a` is their normal state.

### 2. Sign in

authentik answers on `https://authentik.demo.svc.<clustername>/`, the address
of `ip#1`, with a certificate it makes itself until you give it yours: your
browser warns about it, see [Use your certificate](#use-your-certificate).
Your users resolve this name with the cluster dns; from a node, without it,
use the address.

Sign in as `akadmin`, with the password the service made:

```
sudo om demo/sec/authentik key decode --name adminpassword
```

Open the admin interface from the user interface, with the `Admin interface`
button. In `Directory` > `Users`, make an admin account of your own, in the
group `authentik Admins`, sign in with it, and deactivate `akadmin`.

### 3. Add an application

In the admin interface, `Applications` > `Applications` > `Create with
provider`:

* a name, `demo`, and its slug, `demo`;
* the provider, `OAuth2/OpenID Provider`, the authorization flow
  `default-provider-authorization-implicit-consent`, and the address of your
  application in `Redirect URIs`.

Your application finds everything it needs at
`https://authentik.demo.svc.<clustername>/application/o/demo/.well-known/openid-configuration`,
and its client id and secret in the page of the provider. In
`Directory` > `Users`, make the accounts of your users: they sign in at the
same address, and find `demo` in their list of applications.

### 4. Move authentik to the other node

Move it, as a failure of its node would:

```
sudo om demo/svc/authentik switch --to <the other node> --wait
```

Connect again: the same name, the same accounts, the same applications. The
pod takes its address again on the other node, and the name follows it.

## Use your certificate

Put the certificate, with its chain, and its key in `/certs` of the volume,
on the node running the service, owned by the user authentik runs as, 1000.
The worker imports them as soon as they are written, and every hour:

```
sudo install -o 1000 -g 1000 -m 0644 sso.example.com.pem /srv/authentik-data.demo.vol.<clustername>/certs/
sudo install -o 1000 -g 1000 -m 0600 sso.example.com.key /srv/authentik-data.demo.vol.<clustername>/certs/
```

Write a renewed certificate the same way, over the old one: the worker
updates it.

The certificate shows in `System` > `Certificates`. In `System` > `Brands`,
edit the default brand, and choose it as its `Web Certificate`: the server
serves it on port 443 within a minute.

## Behind a reverse proxy

For your users on the internet, put authentik behind a reverse proxy
terminating https, the cluster ingress gateway for example, sending the
traffic to port 443, or 80. Tell authentik the address your users use, the
one it builds its links with: in the admin interface, `System` >
`Settings` > `Base URL`, `https://sso.example.com`. `env.url` sets it at the
first start only, when you deploy with `--env url=https://sso.example.com`.

authentik trusts the `X-Forwarded-*` headers of a proxy on a private
address, the usual case in a cluster. The issuer of each OpenID Connect
provider follows the address the application reaches authentik at:
`https://sso.example.com/application/o/demo/` behind the proxy.

authentik deploys its outposts, the LDAP and the RADIUS servers, the proxy
in front of applications without single sign on, on a docker engine it
controls. This service gives it no access to the engine of the node: deploy
the outposts you need as services of their own, with the token authentik
gives in `Applications` > `Outposts`.

## Day to day

### See what happens

The logs of each container, on the node the service runs on (`-f` to follow
them):

```
sudo om demo/svc/authentik container logs 2server
sudo om demo/svc/authentik container logs 3worker
sudo om demo/svc/authentik container logs 1db
```

### Restart authentik

```
sudo om demo/svc/authentik restart --rid container#2server,container#3worker,container#4ready --wait
```

### Back up

Take a dump of the database, while authentik runs:

```
sudo om demo/svc/authentik task run dump --wait
```

The dump is in `/dumps` of the volume, on the node running the service, in
the custom format of `pg_restore`:

```
sudo ls -l /srv/authentik-data.demo.vol.<clustername>/dumps
```

Take one every night, between 2 and 3:

```
sudo om demo/svc/authentik config update --set env.dump_schedule=02:00-03:00
```

Copy the dumps out of the cluster, with `/data` and `/certs`, and remove the
old ones: the volume keeps them all.

### Lost the admin

When no admin can sign in, make a link signing in as `akadmin`, valid for 10
minutes, from a shell in the worker:

```
sudo om demo/svc/authentik container enter 3worker
ak create_recovery_key 10 akadmin
exit
```

Open `https://authentik.demo.svc.<clustername>` followed by the path it
prints, `/recovery/use-token/...`, and set a new password in the settings of
the account.

### Upgrade authentik

Read the [release notes](https://docs.goauthentik.io/releases/) first, and
take a dump: authentik updates its database as it starts, and does not go
back. Upgrade one version at a time, 2026.8 to 2026.11, not 2026.5 to
2026.11. The server and the worker run the same image:

```
sudo om demo/svc/authentik task run dump --wait
sudo om demo/svc/authentik config update --set env.authentik_image=ghcr.io/goauthentik/server:<version>
sudo om demo/svc/authentik restart --rid container#2server,container#3worker,container#4ready --wait
```

The image of the database is `env.db_image`. A new major version of postgres
needs a dump and a restore of the database: do not change it in place.
authentik supports postgres 14 to 18.

## Remove the service

```
sudo om demo/svc/authentik purge --wait
```

`purge` removes the service, and leaves its volume,
`demo/vol/authentik-data`, with the database, its dumps and your files, and
the sec: deploy again, and authentik is back as it was. When you need them
no more, remove them too:

```
sudo om demo/vol/authentik-data purge --wait
sudo om demo/sec/authentik delete
```
