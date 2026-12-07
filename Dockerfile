FROM otel/opentelemetry-collector-contrib@sha256:3e18fe04181de50bdd72e23ad4a4d6214b54351e63d496f1c58127cc4541ad7f AS otel
FROM almalinux:10-minimal@sha256:61a5d87b6ef31f1db8ac1a6f24fe99bc90e93ecc1234c56a61fc5caf980d8a3b AS final

# renovate: datasource=github-releases depName=just-containers/s6-overlay
ARG S6_OVERLAY_VERSION=3.2.1.0
# renovate: datasource=github-releases depName=apollographql/router
ARG APOLLO_ROUTER_VERSION=2.19.2
# renovate: datasource=github-releases depName=apollographql/apollo-mcp-server
ARG APOLLO_MCP_SERVER_VERSION=2.3.1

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
ADD https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-noarch.tar.xz /tmp
RUN tar -C / -Jxpf /tmp/s6-overlay-noarch.tar.xz

# Calculate which architecture dependent parts we require
RUN case $TARGETARCH in \
    amd64) \
    wget https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-x86_64.tar.xz -O /tmp/s6.tar.xz \
    ;; \
    arm64) \
    wget https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-aarch64.tar.xz -O /tmp/s6.tar.xz \
    ;; \
    *) \
    echo "TARGETARCH $TARGETARCH not recognised, exiting..." \
    exit 1 \
    ;; \
    esac

# Extract the architecture dependent parts
RUN tar -C / -Jxpf /tmp/s6.tar.xz && rm -r /tmp/s6.tar.xz

# Copy our otel collector into our final image
COPY --from=otel /otelcol-contrib /opt/otelcol-contrib
COPY --from=otel /etc/otelcol-contrib /etc/otelcol-contrib

# Install our otelcol service definition
ADD s6_service_definitions/otelcol /etc/s6-overlay/s6-rc.d/otelcol

# Let s6 know about our otelcol service
RUN mkdir -p /etc/s6-overlay/s6-rc.d/user/contents.d/otelcol

# Download the router binary
RUN curl -sSL "https://router.apollo.dev/download/nix/v${APOLLO_ROUTER_VERSION}" | sh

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
