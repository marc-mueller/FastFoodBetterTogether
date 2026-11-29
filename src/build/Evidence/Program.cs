using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using System.Xml.Linq;

// No external packages: the same gate runs in the SDK image and on a developer machine.
try
{
    if (args.Length != 5) throw new ArgumentException("Usage: Evidence collect|verify catalog.json image directory run-id");
    var (mode, catalogPath, image, root, run) = (args[0], args[1], args[2], Path.GetFullPath(args[3]), args[4]);
    using var catalog = JsonDocument.Parse(File.ReadAllText(catalogPath));
    var suites = catalog.RootElement.GetProperty(image).GetProperty("suites").EnumerateArray().ToArray();
    if (suites.Length == 0) throw new InvalidDataException("This image has no test target; use its build/scan requirements.");
    if (mode == "collect")
    {
        // Delete only this collector's output. Never reuse a previous run's evidence.
        if (Directory.Exists(root)) Directory.Delete(root, true);
        Directory.CreateDirectory(root);
        foreach (var suite in suites.Where(s => s.GetProperty("kind").GetString() == "trx"))
        {
            var id = suite.GetProperty("id").GetString()!;
            var project = suite.GetProperty("project").GetString()!;
            var output = Path.Combine(root, id);
            Directory.CreateDirectory(output);
            var started = DateTimeOffset.UtcNow;
            int code;
            var process = new Process { StartInfo = new ProcessStartInfo("dotnet") { RedirectStandardOutput = true, RedirectStandardError = true } };
            foreach (var argument in new[] { "test", "--project", project, "--no-build", "-c", "Release", "--results-directory", output,
                "--report-trx", "--report-trx-filename=results.trx", "--coverlet", "--coverlet-file-prefix=coverage", "--coverlet-output-format=cobertura" })
                process.StartInfo.ArgumentList.Add(argument);
            try
            {
                process.Start();
                var stdout = process.StandardOutput.ReadToEndAsync();
                var stderr = process.StandardError.ReadToEndAsync();
                await process.WaitForExitAsync();
                await File.WriteAllTextAsync(Path.Combine(output, "test.log"), await stdout + await stderr);
                code = process.ExitCode;
            }
            catch (Exception exception)
            {
                await File.WriteAllTextAsync(Path.Combine(output, "test.log"), exception.ToString());
                code = 127;
            }
            await File.WriteAllTextAsync(Path.Combine(output, "status.json"), JsonSerializer.Serialize(new {
                id, project, run, started, completed = DateTimeOffset.UtcNow, exitCode = code
            }));
            Console.WriteLine($"{id}: original exit code {code}; evidence saved to {output}");
        }
        return 0; // Collection succeeds even when tests fail. Verification is mandatory separately.
    }
    if (mode != "verify") throw new ArgumentException("Unknown evidence operation");
    foreach (var suite in suites)
    {
        var id = suite.GetProperty("id").GetString()!;
        var directory = Path.Combine(root, id);
        using var statusDocument = JsonDocument.Parse(Read(Path.Combine(directory, "status.json")));
        var status = statusDocument.RootElement;
        Require(status.GetProperty("id").GetString() == id && status.GetProperty("run").GetString() == run, $"{id}: wrong suite/run");
        Require(status.GetProperty("completed").GetDateTimeOffset() >= status.GetProperty("started").GetDateTimeOffset(), $"{id}: incomplete execution");
        Require(status.GetProperty("exitCode").GetInt32() == 0, $"{id}: test process failed");
        Read(Path.Combine(directory, "test.log"));
        if (suite.GetProperty("kind").GetString() == "trx")
        {
            Require(status.GetProperty("project").GetString() == suite.GetProperty("project").GetString(), $"{id}: wrong project");
            var trx = XDocument.Parse(Read(Path.Combine(directory, "results.trx")));
            XNamespace ns = "http://microsoft.com/schemas/VisualStudio/TeamTest/2010";
            Require(trx.Root?.Name == ns + "TestRun", $"{id}: not TRX");
            var summary = trx.Root!.Element(ns + "ResultSummary") ?? throw new InvalidDataException($"{id}: missing summary");
            var counters = summary.Element(ns + "Counters") ?? throw new InvalidDataException($"{id}: missing counters");
            int Count(string name) => int.Parse(counters.Attribute(name)?.Value ?? throw new InvalidDataException($"Missing {name}"), CultureInfo.InvariantCulture);
            var total = Count("total");
            Require(total > 0 && Count("executed") == total && Count("passed") == total && Count("failed") == 0 &&
                summary.Attribute("outcome")?.Value == "Completed", $"{id}: failed, empty or incomplete test run");
            foreach (var attribute in counters.Attributes().Where(a => a.Name.LocalName is not ("total" or "executed" or "passed")))
                Require(int.Parse(attribute.Value, CultureInfo.InvariantCulture) == 0, $"{id}: non-passing counters");
            var results = trx.Descendants(ns + "UnitTestResult").ToArray();
            Require(results.Length == total && results.All(r => r.Attribute("outcome")?.Value == "Passed"), $"{id}: result/counter mismatch");
            var definitions = trx.Descendants(ns + "UnitTest").ToArray();
            var resultIds = results.Select(r => r.Attribute("testId")?.Value ?? "").ToArray();
            var definitionIds = definitions.Select(d => d.Attribute("id")?.Value ?? "").ToHashSet();
            Require(resultIds.All(id => id.Length > 0) && resultIds.Distinct().Count() == total &&
                definitionIds.SetEquals(resultIds), $"{id}: missing, duplicated or unmatched test identities");
            var assembly = Path.GetFileNameWithoutExtension(suite.GetProperty("project").GetString()!);
            Require(definitions.Length == total && definitions.All(d =>
                Path.GetFileNameWithoutExtension(d.Attribute("storage")?.Value ?? "").Equals(assembly, StringComparison.OrdinalIgnoreCase)), $"{id}: wrong test assembly");
            var coverageFiles = Directory.GetFiles(directory, "*.xml", SearchOption.AllDirectories);
            Require(coverageFiles.Length == 1, $"{id}: missing or ambiguous coverage");
            var coverage = XDocument.Parse(Read(coverageFiles[0])).Root!;
            Require(coverage.Name == "coverage" && int.Parse(coverage.Attribute("lines-valid")?.Value ?? "0", CultureInfo.InvariantCulture) > 0 &&
                coverage.Descendants("class").Any(), $"{id}: empty or malformed coverage");
        }
        else
        {
            Require(status.GetProperty("lintExitCode").GetInt32() == 0, $"{id}: lint failed");
            using var report = JsonDocument.Parse(Read(Path.Combine(directory, "results.json")));
            var json = report.RootElement;
            var total = json.GetProperty("numTotalTests").GetInt32();
            Require(total > 0 && json.GetProperty("success").GetBoolean() && json.GetProperty("numPassedTests").GetInt32() == total &&
                json.GetProperty("numFailedTests").GetInt32() == 0 && json.GetProperty("numPendingTests").GetInt32() == 0, $"{id}: failed or incomplete frontend tests");
            var results = json.GetProperty("testResults").EnumerateArray().ToArray();
            Require(results.Length > 0 && results.All(r => r.GetProperty("status").GetString() == "passed") &&
                results.Sum(r => r.GetProperty("assertionResults").GetArrayLength()) == total &&
                results.SelectMany(r => r.GetProperty("assertionResults").EnumerateArray()).All(r => r.GetProperty("status").GetString() == "passed"), $"{id}: frontend result/counter mismatch");
        }
        Console.WriteLine($"Verified complete evidence: {id} ({run})");
    }
    return 0;
}
catch (Exception exception)
{
    Console.Error.WriteLine($"Evidence rejected: {exception.Message}");
    return 1;
}

static void Require(bool condition, string message)
{
    if (!condition) throw new InvalidDataException(message);
}
static string Read(string path)
{
    var value = File.ReadAllText(path);
    if (string.IsNullOrWhiteSpace(value)) throw new InvalidDataException($"Empty evidence: {path}");
    return value;
}
