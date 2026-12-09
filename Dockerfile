# renovate: datasource=github-releases depName=just-containers/s6-overlay
ARG S6_OVERLAY_VERSION=3.2.1.0
# renovate: datasource=github-release-attachments depName=just-containers/s6-overlay digestVersion=v3.2.1.0
ARG S6_OVERLAY_NOARCH_SHA256=42e038a9a00fc0fef70bf0bc42f625a9c14f8ecdfe77d4ad93281edf717e10c5
# renovate: datasource=github-release-attachments depName=just-containers/s6-overlay digestVersion=v3.2.1.0
ARG S6_OVERLAY_X86_64_SHA256=8bcbc2cada58426f976b159dcc4e06cbb1454d5f39252b3bb0c778ccf71c9435
# renovate: datasource=github-release-attachments depName=just-containers/s6-overlay digestVersion=v3.2.1.0
ARG S6_OVERLAY_AARCH64_SHA256=c8fd6b1f0380d399422fc986a1e6799f6a287e2cfa24813ad0b6a4fb4fa755cc
# renovate: datasource=github-releases depName=apollographql/router
ARG APOLLO_ROUTER_VERSION=2.19.2
# renovate: datasource=github-release-attachments depName=apollographql/router digestVersion=v2.19.2
ARG APOLLO_ROUTER_X86_64_SHA256=87fb9601592093338bba07f54e7cd52059607702a50e1b68de2f9df05c704ca0
# renovate: datasource=github-release-attachments depName=apollographql/router digestVersion=v2.19.2
ARG APOLLO_ROUTER_AARCH64_SHA256=ae1352f458d86426b03dc1ac5dfd96665ea23c4d19d522f4cfae64d4bad0ec1e
# renovate: datasource=github-releases depName=apollographql/apollo-mcp-server
ARG APOLLO_MCP_SERVER_VERSION=2.3.1

# OTEL builder image
FROM otel/opentelemetry-collector-contrib@sha256:3e18fe04181de50bdd72e23ad4a4d6214b54351e63d496f1c58127cc4541ad7f AS otel

# Architecture-specific downloads for x86
FROM scratch AS downloads-amd64
ARG S6_OVERLAY_VERSION
ARG S6_OVERLAY_X86_64_SHA256
ARG APOLLO_ROUTER_VERSION
ARG APOLLO_ROUTER_X86_64_SHA256
ADD --checksum=sha256:${S6_OVERLAY_X86_64_SHA256} \
    https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-x86_64.tar.xz /s6-arch.tar.xz
ADD --checksum=sha256:${APOLLO_ROUTER_X86_64_SHA256} \
    https://github.com/apollographql/router/releases/download/v${APOLLO_ROUTER_VERSION}/router-v${APOLLO_ROUTER_VERSION}-x86_64-unknown-linux-gnu.tar.gz /router.tar.gz

# Architecture-specific downloads for ARM
FROM scratch AS downloads-arm64
ARG S6_OVERLAY_VERSION
ARG S6_OVERLAY_AARCH64_SHA256
ARG APOLLO_ROUTER_VERSION
ARG APOLLO_ROUTER_AARCH64_SHA256
ADD --checksum=sha256:${S6_OVERLAY_AARCH64_SHA256} \
    https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-aarch64.tar.xz /s6-arch.tar.xz
ADD --checksum=sha256:${APOLLO_ROUTER_AARCH64_SHA256} \
    https://github.com/apollographql/router/releases/download/v${APOLLO_ROUTER_VERSION}/router-v${APOLLO_ROUTER_VERSION}-aarch64-unknown-linux-gnu.tar.gz /router.tar.gz

# Alias the architecture-specific download stage for the target architecture to "downloads"
FROM downloads-${TARGETARCH} AS downloads

# Final image
FROM almalinux:10-minimal@sha256:61a5d87b6ef31f1db8ac1a6f24fe99bc90e93ecc1234c56a61fc5caf980d8a3b AS final

ARG S6_OVERLAY_VERSION
ARG S6_OVERLAY_NOARCH_SHA256
ARG APOLLO_ROUTER_VERSION
ARG APOLLO_MCP_SERVER_VERSION
ARG TARGETARCH

LABEL org.opencontainers.image.vendor="Apollo GraphQL"
LABEL org.opencontainers.image.title="Apollo Runtime"
LABEL org.opencontainers.image.description="A GraphQL Runtime for serving Supergraphs and enabling AI"
LABEL com.apollographql.router.version=$APOLLO_ROUTER_VERSION
LABEL com.apollographql.mcp-server.version=$APOLLO_MCP_SERVER_VERSION

ARG TARGETARCH
USER root
WORKDIR /opt

# Create runtime user
RUN microdnf install -y shadow-utils \
 && useradd --system --uid 1001 --user-group --no-create-home \
            --home-dir /opt/router --shell /usr/sbin/nologin runtime \
 && microdnf remove -y shadow-utils && microdnf clean all

# Install dependencies to aid build
RUN microdnf install -y tar xz wget which gzip bsdtar && ln -sf /usr/bin/bsdtar /usr/bin/tar

# Add all the s6 init supervise stuff.
# Firstly download the no-arch bits
ADD --checksum=sha256:${S6_OVERLAY_NOARCH_SHA256} https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-noarch.tar.xz /tmp
RUN tar -C / -Jxpf /tmp/s6-overlay-noarch.tar.xz

# Extract the architecture dependent parts
COPY --from=downloads /s6-arch.tar.xz /tmp/
RUN tar -C / -Jxpf /tmp/s6-arch.tar.xz && rm -r /tmp/s6-arch.tar.xz

# Copy our otel collector into our final image
COPY --from=otel /otelcol-contrib /opt/otelcol-contrib
COPY --from=otel /etc/otelcol-contrib /etc/otelcol-contrib

# Install our otelcol service definition
ADD s6_service_definitions/otelcol /etc/s6-overlay/s6-rc.d/otelcol

# Let s6 know about our otelcol service
RUN mkdir -p /etc/s6-overlay/s6-rc.d/user/contents.d/otelcol

# Install the router binary
COPY --from=downloads /router.tar.gz /tmp/
RUN tar -xzf /tmp/router.tar.gz -C /tmp \
 && mv /tmp/dist/router /opt/router \
 && rm -rf /tmp/router.tar.gz /tmp/dist \
 && /opt/router --version

# Add a default copy of the router config file
RUN mkdir -p /config
ADD config/router_config.yaml /config/router_config.yaml

# Install our router service definition
ADD s6_service_definitions/router /etc/s6-overlay/s6-rc.d/router

# Let s6 know about our router service
RUN mkdir -p /etc/s6-overlay/s6-rc.d/user/contents.d/router

# Install our mcp server
RUN curl -sSL "https://mcp.apollo.dev/download/nix/v${APOLLO_MCP_SERVER_VERSION}" | sh

# Add a default copy of the mcp config file
ADD config/mcp_config.yaml /config/mcp_config.yaml

# Install our mcp service definition
ADD s6_service_definitions/mcp /etc/s6-overlay/s6-rc.d/mcp

# Create a folder for operations
RUN mkdir -p /config/operations

# Let s6 know about our mcp service
RUN mkdir -p /etc/s6-overlay/s6-rc.d/user/contents.d/mcp

# Add a Health Check To Ensure The Router Is Running Properly
HEALTHCHECK --timeout=3s CMD curl -sf http://localhost:8088/health || exit 1

# Use the s6 init process to control our services
ENTRYPOINT ["/init"]
