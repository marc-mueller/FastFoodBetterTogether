# Define build arguments for the base ASP.NET and SDK images and their versions.
# These arguments allow us to easily change the base images if needed.
ARG IMAGE_NET_ASPNET=mcr.microsoft.com/dotnet/aspnet
ARG IMAGE_NET_SDK=mcr.microsoft.com/dotnet/sdk
ARG IMAGE_NET_ASPNET_VERSION=11.0.0
ARG IMAGE_NET_SDK_VERSION=11.0.100

# Allow a suffix to be appended to the final ASP.NET image for development customization.
# This can be overridden at build time with --build-arg ASPNET_SUFFIX=-resolute-chiseled-extra
ARG ASPNET_SUFFIX=-resolute-chiseled-extra
ARG IMAGE_NODE=node:26.13.1-bookworm-slim

# ---------------------------------------------------------------------
# Stage 1: Create the base runtime image from ASP.NET
# ---------------------------------------------------------------------

# Use the official ASP.NET runtime image with the specified version.
FROM ${IMAGE_NET_ASPNET}:${IMAGE_NET_ASPNET_VERSION}${ASPNET_SUFFIX} AS base
# Set the working directory in the container where the app will run.
WORKDIR /app
EXPOSE 8080
USER $APP_UID

# ---------------------------------------------------------------------
# Stage 2: Build the application
# ---------------------------------------------------------------------

# Use the .NET SDK image which includes tools for building the app.
FROM ${IMAGE_NET_SDK}:${IMAGE_NET_SDK_VERSION} AS build
# Set the working directory where the source code will be copied.
WORKDIR /src
COPY build/Evidence/ /tmp/evidence-src/
RUN dotnet publish /tmp/evidence-src/Evidence.csproj -c Release -o /evidence
COPY ["Directory.Build.props", "."]

# Copy project files for different parts of the solution to enable caching of the restore step.
COPY ["services/frontendselfservicepos/FrontendSelfServicePos/FrontendSelfServicePos.csproj", "services/frontendselfservicepos/FrontendSelfServicePos/packages.lock.json", "services/frontendselfservicepos/FrontendSelfServicePos/"]
COPY ["common/FastFood.Common/FastFood.Common.csproj", "common/FastFood.Common/packages.lock.json", "common/FastFood.Common/"]
COPY ["common/FastFood.Observability.Common/FastFood.Observability.Common.csproj", "common/FastFood.Observability.Common/packages.lock.json", "common/FastFood.Observability.Common/"]
COPY ["common/FastFood.FeatureManagement.Common/FastFood.FeatureManagement.Common.csproj", "common/FastFood.FeatureManagement.Common/packages.lock.json", "common/FastFood.FeatureManagement.Common/"]
COPY ["services/order/OrderService.Common/OrderService.Common.csproj", "services/order/OrderService.Common/packages.lock.json", "services/order/OrderService.Common/"]
COPY ["services/frontendselfservicepos/FrontendSelfServicePos.Unit.Tests/FrontendSelfServicePos.Unit.Tests.csproj", "services/frontendselfservicepos/FrontendSelfServicePos.Unit.Tests/packages.lock.json", "services/frontendselfservicepos/FrontendSelfServicePos.Unit.Tests/"]
ENV RestoreLockedMode=true

# Run dotnet restore for each project.
# If a secret NuGet configuration file is provided, it will be used during restore.
RUN --mount=type=secret,id=nugetconfig,required=false \
    sh -c 'set -eu; if [ -f /run/secrets/nugetconfig ]; then \
              dotnet restore --configfile /run/secrets/nugetconfig "services/frontendselfservicepos/FrontendSelfServicePos/FrontendSelfServicePos.csproj"; \
              dotnet restore --configfile /run/secrets/nugetconfig "services/frontendselfservicepos/FrontendSelfServicePos.Unit.Tests/FrontendSelfServicePos.Unit.Tests.csproj"; \
          else \
              dotnet restore "services/frontendselfservicepos/FrontendSelfServicePos/FrontendSelfServicePos.csproj"; \
              dotnet restore "services/frontendselfservicepos/FrontendSelfServicePos.Unit.Tests/FrontendSelfServicePos.Unit.Tests.csproj"; \
          fi'

# Copy the remainder of the source code to the container.
COPY . .

# Publish the runtime payload once. The later publish stage inherits it through
# the test stage, so the final image is test-gated without compiling it again.
RUN dotnet publish "services/frontendselfservicepos/FrontendSelfServicePos/FrontendSelfServicePos.csproj" -c Release -o /app/publish --no-restore /p:UseAppHost=false
RUN dotnet build "services/frontendselfservicepos/FrontendSelfServicePos.Unit.Tests/FrontendSelfServicePos.Unit.Tests.csproj" -c Release --no-restore

# ---------------------------------------------------------------------
# Stage 3: Run tests
# ---------------------------------------------------------------------

FROM build AS test
ARG EVIDENCE_RUN_ID=local
RUN dotnet /evidence/Evidence.dll collect build/images.json frontendselfservicepos /testresults "$EVIDENCE_RUN_ID"

# Collect frontend lint/test evidence independently of the .NET test outcome.
FROM ${IMAGE_NODE} AS client-dependencies
WORKDIR /src
# Use separate COPY commands to ensure no issues with file existence
COPY services/frontendselfservicepos/FrontendSelfServicePos/clientapp/package.json services/frontendselfservicepos/FrontendSelfServicePos/clientapp/
COPY services/frontendselfservicepos/FrontendSelfServicePos/clientapp/package-lock.json services/frontendselfservicepos/FrontendSelfServicePos/clientapp/
WORKDIR /src/services/frontendselfservicepos/FrontendSelfServicePos/clientapp
# If a secret npmrc configuration file is provided, it will be used during npm install.
RUN --mount=type=secret,id=npmrc,required=false \
    sh -c 'set -eu; if [ -f /run/secrets/npmrc ]; then \
              npm ci --userconfig /run/secrets/npmrc; \
          else \
              npm ci; \
          fi'

FROM client-dependencies AS client-test
COPY services/frontendselfservicepos/FrontendSelfServicePos/clientapp .
COPY build/collect-client.mjs /collect-client.mjs
ARG EVIDENCE_RUN_ID=local
RUN node /collect-client.mjs frontendselfservicepos-client "$EVIDENCE_RUN_ID"

FROM client-test AS client-build
RUN npm run build

# Combine both ecosystems before the mandatory final-image gate.
FROM test AS collected
COPY --from=client-test /testresults/frontendselfservicepos-client /testresults/frontendselfservicepos-client

FROM scratch AS test-results
COPY --from=collected /testresults /

FROM collected AS test-gate
RUN dotnet /evidence/Evidence.dll verify build/images.json frontendselfservicepos /testresults "$EVIDENCE_RUN_ID"

FROM test-gate AS publish
# The tested stage already contains the published runtime payload.

# Modify file permissions: directories get 755 and files get 644 for better security and accessibility.
RUN find /app/publish -type d -exec chmod 755 {} \; && \
    find /app/publish -type f -exec chmod 644 {} \;

# ---------------------------------------------------------------------
# Stage 6: Create the final runtime image
# ---------------------------------------------------------------------

# Use the ASP.NET image with optional suffix applied.
FROM base AS final
# Set the working directory inside the container where the app will run.
WORKDIR /app

# Copy the published application from the publish stage into the final image.
COPY --from=publish /app/publish .
COPY --from=client-build /src/services/frontendselfservicepos/FrontendSelfServicePos/clientapp/dist ./wwwroot

# Define the entry point of the container: run the FrontendSelfServicePos.dll using dotnet.
ENTRYPOINT ["dotnet", "FrontendSelfServicePos.dll"]
