#!/bin/sh
set -eu

mongosh --quiet --host mongodb --username "$MONGO_INITDB_ROOT_USERNAME" --password "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin <<'JS' >/dev/null
const setName = process.env.MONGO_REPLICA_SET;
try {
  rs.status();
} catch (error) {
  if (error.code === 94 || error.codeName === "NotYetInitialized") {
    rs.initiate({_id: setName, members: [{_id: 0, host: "mongodb:27017"}]});
  } else {
    throw error;
  }
}
let primary = false;
for (let i = 0; i < 60; i += 1) {
  const hello = db.getSiblingDB("admin").runCommand({hello: 1});
  primary = hello.ok === 1 && hello.isWritablePrimary === true && hello.setName === setName;
  if (primary) break;
  sleep(1000);
}
if (!primary) throw new Error("MongoDB did not elect a primary");
for (const name of ["demo", "test"]) {
  const target = db.getSiblingDB(name);
  const current = target.getUser(process.env.APP_USER);
  const spec = {pwd: process.env.APP_PASSWORD, roles: [{role: "readWrite", db: name}]};
  if (current) target.updateUser(process.env.APP_USER, spec);
  else target.createUser({user: process.env.APP_USER, ...spec});
}
const status = rs.status();
if (status.set !== setName || status.myState !== 1) throw new Error("MongoDB replica set verification failed");
JS
echo 'mongodb bootstrap complete'
