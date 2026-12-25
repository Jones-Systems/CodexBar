FROM swift:6.3.3-noble
COPY ca-bundle.crt /usr/local/share/ca-certificates/agent.crt
COPY ca-bundle.crt /etc/ssl/certs/ca-certificates.crt
RUN sed -i 's#http://#https://#g' /etc/apt/sources.list.d/*.sources && apt-get -o Acquire::https::CAInfo=/usr/local/share/ca-certificates/agent.crt update -q && apt-get -o Acquire::https::CAInfo=/usr/local/share/ca-certificates/agent.crt install -y -q libsqlite3-dev libcurl4-openssl-dev python3 git procps lsof util-linux jq ripgrep tzdata tzdata-legacy locales >/dev/null
RUN mkdir -p /github && ln -sf /usr/share/zoneinfo/Etc/UTC /etc/localtime
