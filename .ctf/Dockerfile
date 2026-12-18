# Images runtime du TP, construites hors-ligne depuis les binaires de .ctf/bin.
FROM mirror.gcr.io/library/alpine:3.21 AS engine
ARG TARGETARCH
COPY bin/ctf-engine-linux-${TARGETARCH}.gz /tmp/engine.gz
RUN gunzip -c /tmp/engine.gz > /usr/local/bin/ctf-engine && chmod 755 /usr/local/bin/ctf-engine && rm /tmp/engine.gz
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/ctf-engine"]

FROM mirror.gcr.io/library/alpine:3.21 AS reference
ARG TARGETARCH
COPY bin/reference-webhook-linux-${TARGETARCH}.gz /tmp/ref.gz
RUN gunzip -c /tmp/ref.gz > /theodo-policy-injector && chmod 755 /theodo-policy-injector && rm /tmp/ref.gz
USER 65532:65532
EXPOSE 8443
ENTRYPOINT ["/theodo-policy-injector"]
