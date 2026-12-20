ARG IMAGE
FROM ${IMAGE}
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      systemd systemd-sysv dbus openssh-server openssh-client python3 sudo
RUN useradd -m -s /bin/bash tester && echo 'tester ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/tester \
    && rm -f /run/nologin
# What cloud images ship, and what the role has to win against
RUN echo 'PasswordAuthentication yes' > /etc/ssh/sshd_config.d/50-cloud-init.conf
CMD ["/sbin/init"]
