# Node 26 is the current LTS line (node:lts-alpine); dependabot bumps the patch version.
FROM node:26.13.1-alpine3.24@sha256:6bd9ab43c0ec0190ca7b2d193906cb8b7edf6e7f4afa43ddeccd6452710bffb5

ENV PYRET_COMPILER=ts
ENV NODE_OPTIONS="--localstorage-file=/tmp/node-localstorage"
ENV PATH="/opt/pyret/node_modules/.bin:${PATH}"

WORKDIR /opt/pyret

COPY package.json package-lock.json .npmrc ./

# install packages required to run the tests:
# - bash: bin/run.sh and bin/run-tests.sh are bash scripts
# - gawk: adds markers to the test file
# - jq: writes results.json
RUN apk add --no-cache \
    bash \
    gawk \
    jq && \
    npm ci --ignore-scripts --no-audit --no-fund && \
    npm cache clean --force && \
    # purposefully not including these two expected dependencies
    sed -i "s/vegaMin = nodeRequire(.*);/vegaMin = {};/" node_modules/pyret-npm/pyret-lang/build/ts-compiler/bundled-node-deps.js && \
    sed -i "s/canvas = require(\"canvas\");/canvas = {};/" node_modules/pyret-npm/pyret-lang/build/ts-compiler/bundled-node-deps.js && \
    echo "module.exports = {};" > node_modules/pyret-npm/node_modules/canvas/index.js && \
    # Remove the legacy compiler
    rm -rf node_modules/pyret-npm/pyret-lang/build/phaseA

WORKDIR /opt/test-runner
COPY . .
ENTRYPOINT ["/opt/test-runner/bin/run.sh"]
