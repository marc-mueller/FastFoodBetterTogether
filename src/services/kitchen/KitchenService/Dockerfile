# Define build arguments for the base ASP.NET and SDK images and their versions.
# These arguments allow us to easily change the base images if needed.
ARG IMAGE_NET_ASPNET=mcr.microsoft.com/dotnet/aspnet
ARG IMAGE_NET_SDK=mcr.microsoft.com/dotnet/sdk
ARG IMAGE_NET_ASPNET_VERSION=11.0.0
ARG IMAGE_NET_SDK_VERSION=11.0.100

# Allow a suffix to be appended to the final ASP.NET image for development customization.
# This can be overridden at build time with --build-arg ASPNET_SUFFIX=
ARG ASPNET_SUFFIX=-resolute-chiseled-extra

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
COPY ["common/FastFood.Common/FastFood.Common.csproj", "common/FastFood.Common/packages.lock.json", "common/FastFood.Common/"]
COPY ["common/FastFood.Observability.Common/FastFood.Observability.Common.csproj", "common/FastFood.Observability.Common/packages.lock.json", "common/FastFood.Observability.Common/"]
COPY ["common/FastFood.FeatureManagement.Common/FastFood.FeatureManagement.Common.csproj", "common/FastFood.FeatureManagement.Common/packages.lock.json", "common/FastFood.FeatureManagement.Common/"]
COPY ["services/kitchen/KitchenService/KitchenService.csproj", "services/kitchen/KitchenService/packages.lock.json", "services/kitchen/KitchenService/"]
COPY ["services/kitchen/KitchenService.Common/KitchenService.Common.csproj", "services/kitchen/KitchenService.Common/packages.lock.json", "services/kitchen/KitchenService.Common/"]
COPY ["services/order/OrderService.Common/OrderService.Common.csproj", "services/order/OrderService.Common/packages.lock.json", "services/order/OrderService.Common/"]
COPY ["services/kitchen/KitchenService.Common.Unit.Tests/KitchenService.Common.Unit.Tests.csproj", "services/kitchen/KitchenService.Common.Unit.Tests/packages.lock.json", "services/kitchen/KitchenService.Common.Unit.Tests/"]
COPY ["services/kitchen/KitchenService.Unit.Tests/KitchenService.Unit.Tests.csproj", "services/kitchen/KitchenService.Unit.Tests/packages.lock.json", "services/kitchen/KitchenService.Unit.Tests/"]
ENV RestoreLockedMode=true

# Run dotnet restore for each project.
# If a secret NuGet configuration file is provided, it will be used during restore.
RUN --mount=type=secret,id=nugetconfig,required=false \
    sh -c 'set -eu; if [ -f /run/secrets/nugetconfig ]; then \
              dotnet restore --configfile /run/secrets/nugetconfig "services/kitchen/KitchenService/KitchenService.csproj"; \
              dotnet restore --configfile /run/secrets/nugetconfig "services/kitchen/KitchenService.Common.Unit.Tests/KitchenService.Common.Unit.Tests.csproj"; \
              dotnet restore --configfile /run/secrets/nugetconfig "services/kitchen/KitchenService.Unit.Tests/KitchenService.Unit.Tests.csproj"; \
          else \
              dotnet restore "services/kitchen/KitchenService/KitchenService.csproj"; \
              dotnet restore "services/kitchen/KitchenService.Common.Unit.Tests/KitchenService.Common.Unit.Tests.csproj"; \
              dotnet restore "services/kitchen/KitchenService.Unit.Tests/KitchenService.Unit.Tests.csproj"; \
          fi'

# Copy the remainder of the source code to the container.
COPY . .

# Publish the runtime payload once. The later publish stage inherits it through
# the test stage, so the final image is test-gated without compiling it again.
RUN dotnet publish "services/kitchen/KitchenService/KitchenService.csproj" -c Release -o /app/publish --no-restore /p:UseAppHost=false
RUN dotnet build "services/kitchen/KitchenService.Common.Unit.Tests/KitchenService.Common.Unit.Tests.csproj" -c Release --no-restore
RUN dotnet build "services/kitchen/KitchenService.Unit.Tests/KitchenService.Unit.Tests.csproj" -c Release --no-restore

# ---------------------------------------------------------------------
# Stage 3: Run tests
# ---------------------------------------------------------------------

FROM build AS test
ARG EVIDENCE_RUN_ID=local
RUN dotnet /evidence/Evidence.dll collect build/images.json kitchenservice /testresults "$EVIDENCE_RUN_ID"

FROM test AS collected

FROM scratch AS test-results
COPY --from=collected /testresults /

FROM collected AS test-gate
RUN dotnet /evidence/Evidence.dll verify build/images.json kitchenservice /testresults "$EVIDENCE_RUN_ID"

FROM test-gate AS publish
# The tested stage already contains the published runtime payload.

# Modify file permissions: directories get 755 and files get 644 for better security and accessibility.
RUN find /app/publish -type d -exec chmod 755 {} \; && \
    find /app/publish -type f -exec chmod 644 {} \;

# ---------------------------------------------------------------------
# Stage 5: Create the final runtime image
# ---------------------------------------------------------------------

# Use the ASP.NET image with optional suffix applied.
FROM base AS final
# Set the working directory inside the container where the app will run.
WORKDIR /app

# Copy the published application from the publish stage into the final image.
COPY --from=publish /app/publish .

# Define the entry point of the container: run the KitchenService.dll using dotnet.
ENTRYPOINT ["dotnet", "KitchenService.dll"]
