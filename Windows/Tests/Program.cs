using GProCopilot;

await ConnectionTests.Run();
Console.WriteLine("Connection tests passed");
await ControlTests.Run();
Console.WriteLine("Monitor control tests passed");
await PlatformTests.Run();
Console.WriteLine("Windows platform tests passed");
AutomationTests.Run();
Console.WriteLine("Automation tests passed");
