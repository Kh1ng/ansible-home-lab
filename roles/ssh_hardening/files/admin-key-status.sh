#!/bin/sh
# Prints "ready" if the account exists and has a key sshd will accept, else the reason it does not.
# When in doubt it says no, because the answer decides whether passwords are turned off.
user=$1
entry=$(getent passwd "$user") || { echo "account $user does not exist"; exit 0; }
uid=$(echo "$entry" | cut -d: -f3)
home=$(echo "$entry" | cut -d: -f6)
keys=$home/.ssh/authorized_keys

# Plain keys only: a line starting with options (command=, from=) may not allow a normal login.
grep -E '^(ssh-ed25519|sk-ssh-ed25519@openssh\.com|ssh-rsa) ' "$keys" 2>/dev/null \
  | ssh-keygen -lf - >/dev/null 2>&1 || { echo "$user has no usable key in $keys"; exit 0; }

# StrictModes: sshd ignores the file if someone else could have changed it.
for path in "$home" "$home/.ssh" "$keys"; do
  owner=$(stat -Lc %u "$path")
  if [ "$owner" != 0 ] && [ "$owner" != "$uid" ] || [ -n "$(find -L "$path" -maxdepth 0 -perm /022)" ]; then
    echo "sshd would ignore $user's key: fix the owner or permissions of $path"; exit 0
  fi
done
echo ready
