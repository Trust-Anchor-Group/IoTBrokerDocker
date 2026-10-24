# IoT Broker Docker image

Packages the prebuilt, self-contained .NET 8 Linux gateway with the IoT Broker
(Neuron), NeuroLedger, TagLight theme, and 17 gateway utilities. The service runs
as the .NET image's `app` user (UID/GID 1654:1654).

## Prepare the build inputs

Place these checkouts beside one another: `IoTBrokerDocker`, `IoTGateway`,
`iotbroker`, and `neuro-ledger`. Docker packages existing build outputs; it does
not compile the application.

The preparation helper builds these module projects and their dependencies in Release:

- `iotbroker/Waher.Service.IoTBroker/Waher.Service.IoTBroker.csproj`
- `neuro-ledger/Waher.Service.NeuroLedger/Waher.Service.NeuroLedger.csproj`
- `iotbroker/Themes/TAG.Theme.Light/TAG.Theme.Light.csproj`

The first two produce their assemblies, manifests, dependencies and content
in `bin/Release/netstandard2.1/`. TagLight produces its manifest and
`Root/Themes/TagLight/` in `bin/Release/netstandard2.0/`.

From PowerShell in this repository:

```powershell
.\Publish-Linux.ps1
```

This requires the .NET SDK. It publishes the gateway service into
`IoTGateway/Waher.IoTGateway.Svc/bin/Release/PublishOutputLinux/` and the utilities
into their respective `bin/Release/PublishOutputLinux/linux-x64/` directories,
then builds Broker, NeuroLedger and TagLight and checks required artifacts.
`Docker.Build.targets` disables local development installation and source-swapping
hooks on the gateway, modules and themes for these builds; the checked-out source
files are used. Other project build hooks remain active.
Use `-SkipService` to retain an already published gateway service and
`-SkipUtilities` to retain already published utilities. All outputs are still
validated. `-SourceRoot`, `-BrokerRoot`, and
`-LedgerRoot` can select source checkouts for publishing and validation; Docker
still expects the directory names and paths above in its build context, including
case: `IoTGateway`, `iotbroker`, and `neuro-ledger`.

All service and utility outputs must be self-contained `linux-x64` builds.
Re-publish with a patched .NET SDK to update their bundled runtime; updating the
base image alone does not update that runtime. Build gateway and module outputs
from compatible source revisions and dependencies. The image copies complete
service and module output directories, so new dependencies and content are
included automatically. Module output overlays are applied in NeuroLedger,
then Broker order; Broker content takes precedence. Utilities copy only their
own named artifacts. The service's published assemblies are restored after the
module overlays to preserve its resolved dependencies and self-contained runtime;
module-only assemblies remain included. Keep secrets and unrelated
files out of these output directories.

## Build

From the parent directory:

```sh
docker build --platform linux/amd64 \
  -f IoTBrokerDocker/Dockerfile \
  -t iotbroker:local .
```

Or from PowerShell in this repository:

```powershell
docker build --platform linux/amd64 -f .\Dockerfile -t iotbroker:local ..
```

The final `..` supplies all sibling checkouts as the build context. If `COPY`
reports a missing input, publish or build that project first. An empty output
directory does not fix missing artifacts. The Dockerfile-specific ignore file
limits the context to the required build outputs and Broker configuration.

The image uses `iotbroker/Waher.Neuron.Setup.Windows/Gateway.config`, overlays
the TagLight resources, seeds the data directory, and installs the NeuroLedger
and Broker Linux manifests before declaring the persistent volume.

## Run

Copy `IoTBroker.env` to a private file, configure it for your deployment, and
supply it at runtime. Protect the file and do not commit credentials. Settings
are not Docker build arguments.

Use unquoted `NAME=value` assignments for `docker run --env-file`. Comments must
be on separate lines starting with `#`; inline comments and surrounding quotes
become part of the value. Recreate the container after changing its environment
file; restarting retains its old environment.

```sh
docker volume create iotbroker-data
docker run -d --name iotbroker \
  --env-file ./broker.private.env \
  --mount 'type=volume,source=iotbroker-data,target=/var/lib/IoT Gateway' \
  --sysctl net.ipv4.ip_unprivileged_port_start=0 \
  -p 8080:80 -p 8443:443 \
  -p 5222:5222 -p 5269:5269 \
  iotbroker:local
```

The sysctl permits the non-root service to bind its configured privileged ports.
Configure the domain and certificates before using HTTPS. The template retains
Broker defaults for domain use, encryption, legal identity, and TagLight.
Publish additional ports as required by your deployment:

| Protocol | Container TCP ports |
| --- | --- |
| HTTP / HTTPS | 80 / 443 |
| XMPP client / server | 5222 / 5269 |
| SOCKS5 | 1080 |
| SMTP | 25, 587 |
| FTP / FTPS | 21 / 990 |
| FTP passive data | 50000–50009 |

`EXPOSE` documents these ports; it does not publish them. For FTP, configure
passive addressing and port mappings to match the broker configuration.

New empty Docker volumes receive the initial configuration and content.
Existing volumes retain their data; the service handles content updates using
its manifests. Bind mounts hide the image's seeded contents and must be
initialized and writable by UID 1654. Before migrating an existing deployment,
stop the old container and make its data volume writable by UID/GID 1654:1654.
The image does not change existing volume ownership at startup.

XMPP communication logging defaults to `false`; set `GATEWAY_XMPP_LOG=true`
when needed for diagnostics. New installations store backup keys in
`/var/lib/IoT Gateway/Keys` and backups in `/var/lib/IoT Gateway/Backup`.
Both directories persist in the data volume; use a separately protected mount
for keys when independent storage is required. Existing backup keys are not
moved automatically; retain their configured location or migrate them before
changing an existing deployment's configuration.
