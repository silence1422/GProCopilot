using System.Text.Json;

namespace GProCopilot;

public interface IAgent
{
    JsonElement Caps { get; }
    Task<JsonElement> RequestAsync(string command, object? parameters = null, CancellationToken ct = default);
}
