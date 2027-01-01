# Node 26 is the current LTS line (node:lts-alpine); dependabot bumps the patch version.
FROM node:26.15.1-alpine3.24@sha256:dd6f241b9c59c6b93629e3b597f4581a834bce342b9834a68cd6cb264abe113f

ENV PYRET_COMPILER=ts
ENV NODE_OPTIONS="--localstorage-file=/tmp/node-localstorage"
ENV PATH="/opt/pyret/node_modules/.bin:${PATH}"

WORKDIR /opt/pyret

COPY package.json package-lock.json .npmrc ./

# install packages required to run the tests:
# - bash: bin/run.sh and bin/run-tests.sh are bash scripts
# - python3: bin/run.py runs Pyret and writes results.json
RUN apk add --no-cache \
    bash \
    python3 && \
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
