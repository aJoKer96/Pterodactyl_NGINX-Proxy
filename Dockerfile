FROM debian:13-slim
ENV DEBIAN_FRONTEND=noninteractive HOME=/home/container USER=container PATH=/opt/nginx-proxy:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
RUN set -eux; \
    printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d; chmod 0755 /usr/sbin/policy-rc.d; \
    apt-get -o Acquire::Retries=3 update --error-on=any; apt-get -o Acquire::Retries=3 upgrade -y; \
    apt-get -o Acquire::Retries=3 install -y --no-install-recommends nginx certbot ca-certificates curl openssl gettext-base util-linux python3; \
    rm -f /usr/sbin/policy-rc.d; rm -rf /var/lib/apt/lists/*; \
    groupadd -g 1000 container; useradd -u 1000 -g 1000 -m -d /home/container -s /bin/bash container
COPY docker/ /opt/nginx-proxy/
COPY examples/ /opt/nginx-proxy/examples/
RUN chmod 0755 /opt/nginx-proxy/start.sh /opt/nginx-proxy/proxyctl /opt/nginx-proxy/cert-health; chown -R root:root /opt/nginx-proxy
USER 1000:1000
WORKDIR /home/container
EXPOSE 80/tcp 443/tcp
STOPSIGNAL SIGTERM
HEALTHCHECK --interval=30m --timeout=15s --start-period=2m --retries=2 CMD proxyctl status && proxyctl cert-health
CMD ["/opt/nginx-proxy/start.sh"]
