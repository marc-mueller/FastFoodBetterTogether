# A small .NET build makes cross-builder reuse visible without restoring FastFood's full graph.
FROM mcr.microsoft.com/dotnet/sdk:11.0.100 AS build
WORKDIR /app
COPY Demo.csproj .
RUN dotnet restore Demo.csproj
COPY Program.cs .
RUN dotnet publish Demo.csproj -c Release --no-restore -o /out
FROM scratch AS final
COPY --from=build /out /
