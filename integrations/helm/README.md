# Mailadmin with docker-mailserver on Kubernetes

Install this example as a separate Helm release in the same namespace as
[docker-mailserver](https://github.com/docker-mailserver/docker-mailserver-helm).
The chart uses an existing database, Secret and configuration volume. It does
not install or upgrade the mail server.

## Start with the UI

Prepare an empty MySQL or MariaDB database for Mailadmin and a Secret in the
mail server's namespace with these keys:

* `DATABASE_URL` (e.g. `mysql2://user:password@db.example.com/mailadmin`, with
  permission to run migrations)
* `SECRET_KEY_BASE` (a persistent Rails secret)
* `API_TOKEN` (a private, non-empty token for the export API)

Adjust the hostnames and Secret name below. Run these commands from
`integrations/helm`, replacing `mail` with your namespace.

```sh
helm install ui ./mailadmin -n mail --wait \
  --set existingSecret=mailadmin-secrets \
  --set mailserverHostname=mail.example.com \
  --set webmailHostname=webmail.example.com
kubectl -n mail exec -it deployment/mailadmin-ui -c mailadmin -- bundle exec rails console
```

Follow [User setup](../../README.md#user-setup-in-production-environment)
in the console. Route your HTTPS reverse proxy to the internal Service
`mailadmin-ui` on port 3000. Populate and verify the domains, accounts and
aliases in Mailadmin before enabling exports. For production, pin the
[images](mailadmin/values.yaml) to the versions you have tested.

## Enable configreload

**Back up the existing configuration first.** On startup configreload writes
`postfix-accounts.cf` and `postfix-virtual.cf` from the Mailadmin database.
It does not import existing files. An empty database can erase the active
account and alias configuration.

* Inspect the mail server Pod's volumes and mounts with
  `kubectl -n mail describe pod <mailserver-pod>`. Find the **configuration**
  PVC (not the mailbox data PVC). Use the actual claim name below. If the
  mount uses a directory within the claim, also set `mailConfigSubPath` to
  that same directory.
* The claim and its storage backend must support `ReadWriteMany` for Pods
  on different nodes, and configreload needs write access. A read-only
  ConfigMap mount cannot be used for this. Check the
  [aliases and quota settings](../docker-mailserver-configreload/README.md#configuration-requirements-in-docker-mailserver)
  and make sure no other process manages the generated files.

```sh
helm upgrade ui ./mailadmin -n mail --reuse-values --wait --set mailConfigClaim=mail-config
kubectl -n mail logs deployment/mailadmin-ui -c configreload
```

Check the log for an HTTP 200 export and successful file updates. Click
**Reload configuration** in the dashboard and check for another export.
The webhook only listens on the Pod's loopback interface. Its nginx access
log is shared with configreload, the only container mounting the writable
claim. Keep one replica per claim. Upgrades recreate the Pod, briefly
interrupting the UI.

## Check the chart locally

```sh
helm lint --strict ./mailadmin --set existingSecret=example,mailConfigClaim=mail-config
ruby check_chart.rb
```

The rendering tests use Helm, Ruby and Minitest. They need no cluster.
