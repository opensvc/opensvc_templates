# opensvc_templates

This project contains templates for the OpenSVC infrastructure services:

* collector

  The OpenSVC site-wide infrastructure information collector and reporting server.

* oc3

  The OpenSVC collector v3: the agents feed it their status, actions and inventory, browsed and reported on in its web interface. Deployed by an admin of a namespace.
  
* sftp

  An sftp server, an account per user locked in a directory of its own, ssh keys only, with an optional read-only endpoint for a mirroring system. A step by step tutorial. Deployed by an admin of a namespace.

* forgejo

  A git forge with its postgres database and an actions runner, the runner and the docker engine of its jobs in a pod of their own. A step by step tutorial. Deployed by an admin of a namespace.

* keycloak

  An identity and access management server, OpenID Connect and SAML, with its postgres database and its dumps. A step by step tutorial. Deployed by an admin of a namespace.

* authentik

  An identity provider, OAuth2, OpenID Connect and SAML, with its postgres database and its dumps, in a pod held by the signed pause image of kubernetes. A step by step tutorial. Deployed by an admin of a namespace.

* wireguard

  A WireGuard tunnel, its server and its clients each a service of a single instance: set up at the start, cut at the stop, its remote, handshakes and traffic in the status. A step by step tutorial. Deployed by root.

* dns

  The in-cluster nameserver serving the backend networks ip addresses of services.
  
* igw_envoy

  The envoy-based cluster ingress gateway service.
  
* pod

  A container hosting service skeleton : fs.flag, ip.cni from the default backend network, and namespaces-holder container (aka pause).

* hedgedoc

  A template used to deploy the hedgedoc markdown collaborative editor.

* grafana

  A template for quickly deploying and configuring Grafana.

* igw_gobetween

  The gobetween_based cluster ingress gateway service.

* nfs

  A template for setting up an NFS server and configuring network file sharing for clients.

* prometheus
  
  A template for deploying and configuring Prometheus for monitoring and alerting in a cluster environment.

* loki

  A template for setting up and configuring Loki to aggregate and visualize logs in a cluster environment.

* node_exporter

  A template for deploying and configuring Node Exporter to collect and expose system metrics in a cluster environment.

* promtail

  A template for deploying and configuring Promtail to collect and forward logs to Loki in a cluster environment.

* mdadm

  A template for setting up and configuring mdadm to manage and maintain RAID arrays in a Linux environment.

* sozu

  A template for deploying and configuring Sozu as a high-performance HTTP reverse proxy and load balancer.

* guacamole

 A template for deploying Guacamole as a connection manager.

* relay-v3

 A template to deploy a relay heartbeat server compatible with the opensvc v3 agent.
