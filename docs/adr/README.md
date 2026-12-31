# Architecture Decision Records

| ADR | Status | Decision |
| --- | --- | --- |
| [0001](0001-generic-html-app-runtime.md) | Accepted | Use a generic managed HTML application runtime. |
| [0002](0002-sdk-template-product-app-boundary.md) | Accepted | Keep the SDK, starter template, and complete product app as distinct deliverables. |
| [0003](0003-drel-selfhosted-direct-encrypted-push.md) | Accepted | Extend the existing server into the direct encrypted self-hosted Drel push service. |
| [0004](0004-drel-managed-opaque-apns-signer.md) | Accepted | Keep stock-App encrypted delivery opaque while retaining the APNs signer under Drel control. |
| [0005](0005-app-marketing-version-policy.md) | Accepted | App marketing version is a generation number, bumped with a commit per TestFlight upload. |
| [0006](0006-split-drel-product-repository.md) | Accepted | De-couple the SDK from product configuration, then split the Drel product into a separate repository. |
| [0007](0007-shared-apns-provider-token-for-private-gateways.md) | Accepted | Hand private gateways the hourly APNs provider token so their messages reach Apple without passing through the official service. |
| [0008](0008-stored-content-for-self-hosted-pushes.md) | Accepted | Self-hosted gateways store long push content sealed and send the phone a reference; the official service stores nothing. |
