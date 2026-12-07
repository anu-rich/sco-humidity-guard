# InterSystems Supply Chain Orchestrator Community Edition with this application installed.
# The image is built once by `docker compose up -d --build`; see docker/Installer.cls for what the
# build step does inside IRIS.
ARG SCO_IMAGE=containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3
FROM ${SCO_IMAGE}

COPY --chown=irisowner:irisowner . /home/irisowner/app
WORKDIR /home/irisowner/app

# Start IRIS once, install (passwords, IPM, `zpm "load"`, dataset, cubes), stop IRIS.
# Line endings are normalized first, in case the repository was checked out with CRLF.
RUN sed -i 's/\r$//' docker/*.sh docker/install.script \
 && chmod +x docker/*.sh \
 && iris start IRIS quietly \
 && iris session IRIS -U SC < docker/install.script; \
    iris stop IRIS quietly; \
    test -f /home/irisowner/app/.install-ok || { echo "Image build step failed; see the log above." >&2; exit 1; }
