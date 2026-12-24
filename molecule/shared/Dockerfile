FROM ubuntu:26.04

ENV container=docker DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    ca-certificates \
    dbus \
    iproute2 \
    openssh-server \
    procps \
    python3 \
    python3-apt \
    sudo \
    sudo-rs \
    systemd \
    systemd-sysv \
    tzdata \
  && systemctl enable ssh.service

STOPSIGNAL SIGRTMIN+3

CMD ["/sbin/init"]
