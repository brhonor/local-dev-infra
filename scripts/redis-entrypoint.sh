#!/bin/sh
set -eu

acl_file=/data/users.acl
acl_file_tmp="$acl_file.tmp.$$"

# The ACL file is loaded after command-line options. Keep the default user's
# password in the file itself, while preserving the persisted APP_USER rule.
if [ -s "$acl_file" ]; then
  awk '$1 != "user" || $2 != "default"' "$acl_file" >"$acl_file_tmp"
else
  : >"$acl_file_tmp"
fi
escaped_admin_password=$(printf '%s' "$REDIS_ADMIN_PASSWORD" | sed 's/\\/\\\\/g')
printf 'user default on >%s ~* &* +@all\n' "$escaped_admin_password" >>"$acl_file_tmp"
chmod 0600 "$acl_file_tmp"
mv -f "$acl_file_tmp" "$acl_file"

exec /usr/local/bin/docker-entrypoint.sh "$@"
