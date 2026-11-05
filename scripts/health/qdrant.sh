#!/bin/sh
set -eu

exec perl -MIO::Socket::INET -e '
  my $socket = IO::Socket::INET->new(
    PeerAddr => "127.0.0.1", PeerPort => 6333, Proto => "tcp", Timeout => 3
  ) or exit 1;
  print {$socket} "GET /readyz HTTP/1.0\r\nHost: localhost\r\napi-key: $ENV{QDRANT__SERVICE__API_KEY}\r\nConnection: close\r\n\r\n";
  local $/;
  my $response = <$socket> // "";
  close $socket;
  exit($response =~ m{^HTTP/1\.[01] 200\b} ? 0 : 1);
'
