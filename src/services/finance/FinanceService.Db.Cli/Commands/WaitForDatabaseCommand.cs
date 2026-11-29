using System.CommandLine;
using Microsoft.Data.SqlClient;

namespace FinanceService.Db.Cli.Commands;

internal static class WaitForDatabaseCommand
{
    public static Command Create()
    {
        var command = new Command("wait", "Wait up to three minutes for SQL query readiness using CONNECTIONSTRING");
        command.SetAction(async _ =>
        {
            var value = Environment.GetEnvironmentVariable("CONNECTIONSTRING");
            if (string.IsNullOrWhiteSpace(value))
            {
                Console.Error.WriteLine("CONNECTIONSTRING is required.");
                return 1;
            }

            // The target database may not exist until the migration creates it.
            // Keep credentials out of arguments, output and exception messages.
            var builder = new SqlConnectionStringBuilder(value)
            {
                InitialCatalog = "master",
                ConnectTimeout = 5
            };
            using var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(3));
            while (!deadline.IsCancellationRequested)
            {
                try
                {
                    await using var connection = new SqlConnection(builder.ConnectionString);
                    await connection.OpenAsync(deadline.Token);
                    await using var query = new SqlCommand("SELECT 1", connection);
                    await query.ExecuteScalarAsync(deadline.Token);
                    Console.WriteLine("SQL query readiness confirmed.");
                    return 0;
                }
                catch (SqlException) { }
                catch (OperationCanceledException) { break; }
                try { await Task.Delay(TimeSpan.FromSeconds(3), deadline.Token); }
                catch (OperationCanceledException) { break; }
            }
            Console.Error.WriteLine("SQL did not become query-ready within three minutes; no migration was started.");
            return 1;
        });
        return command;
    }
}
