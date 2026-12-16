using System.Collections.Concurrent;
using System.Diagnostics;
using System.Globalization;
using System.IO.Pipes;
using System.Runtime.CompilerServices;
using System.Text.Json;
using WolvesvilleStudio;

namespace DesktopBaseline;

internal static partial class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        if (args is ["--fixture", .. var fixtureArguments])
        {
            Fixture.Run(fixtureArguments);
            return 0;
        }
        if (args is ["--fixtures-only"])
            return CheckFixtures();
        if (args is ["--asset-fixtures-only"])
            return CheckAssetFixtures();
        if (args is ["LEGACY-01"])
        {
            CheckLegacyImport().GetAwaiter().GetResult();
            return 0;
        }
        if (args is ["--crash-host", var profile])
        {
            RunCrashHost(profile).GetAwaiter().GetResult();
            return 0;
        }
        if (args.Length > 1)
        {
            Console.Error.WriteLine("Usage: DesktopBaseline [case-id | --fixtures-only]");
            return 2;
        }
        return Run(args.FirstOrDefault()).GetAwaiter().GetResult();
    }

    private sealed record TestCase(string Id, string Initial, Func<Session, Task> Check,
        bool Gate = false, bool HoldStart = false, bool Background = false, int Scale = 100,
        bool Assets = false, bool Heading = false, bool HoldContinue = false, bool GateContinue = false,
        bool InspectorOnly = false, bool MatchReport = false);

    private static TestCase[] Cases() =>
    [
        new("AUTHOR-01-roundtrip", "Custom", CheckAuthoring, Background: true, InspectorOnly: true),
        new("REPORT-01-match", "Start", CheckCompleteReport, Background: true, HoldContinue: true, MatchReport: true),
        new("REPORT-02-mid-match", "Discussion", CheckPartialReport, Background: true, MatchReport: true),
        new("LP-01-play", "Play", async t => await t.Clicks("Play", "Custom", "Create", "Start")),
        new("LP-01-custom", "Custom", async t => await t.Clicks("Custom", "Create", "Start")),
        new("LP-01-create", "Create", async t => await t.Clicks("Create", "Start")),
        new("LP-01-start", "Start", async t => await t.Clicks("Start")),
        new("LP-01-results", "Continue", async t => await t.Clicks("Continue", "Play again", "OK")),
        new("LP-02", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.Phase("Discussion");
            await t.Set("OK");
            await t.Clicks("OK", "Start");
        }),
        new("LP-02-manual", "Continue", async t =>
        {
            await t.Clicks("Continue");
            await t.Set("Start");
            await t.Clicks("Start");
        }, HoldContinue: true),
        new("LP-03", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.NoClicks(1300);
            var premature = t.Log.Events.Any(item => item.Type == "EVENT_SCAN_PROGRESS"
                && item.Scan?.Stage == "Trong trận");
            await t.Set("Discussion");
            await t.Phase("Discussion");
            if (premature)
                throw new InvalidOperationException("Studio đã báo Trong trận khi fixture còn loading.");
        }, HoldStart: true),
        new("TX-01", "Start", async t =>
        {
            await t.NoClicks(1800);
            await t.Set("gate=1");
            await t.Clicks("Start");
            await Session.Wait(() => t.Log.Events.Any(item => item.Type == "EVENT_TX_UPDATE"
                && item.Key == "Start-ready" && item.State == "active"), "Start-ready active");
        }, Gate: true, Background: true),
        new("TX-02-after", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.Phase("Discussion");
            await t.Set("Continue");
            await t.NoClicks(850);
            await t.Set("gate=1");
            await t.Clicks("Continue", "Play again", "OK");
        }, GateContinue: true),
        new("TX-03-modes", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.Set("gate=1");
            await t.SignalState("Lamp", "active");
            await t.SignalState("Latch", "active");
            await t.SignalState("Pulse", "active");
            await t.Group("All");
            await t.Group("Either");
            await t.Set("gate=0");
            await t.SignalState("Lamp", "inactive");
            await t.SignalState("Pulse", "inactive");
            await t.Group("Either");
            await Session.Wait(() => t.Log.Events.Any(item =>
                item.Scan?.Items.GetValueOrDefault("rule/Wait for both") is { State: "waiting", Detail: var detail }
                && detail.Contains("Lamp", StringComparison.Ordinal)), "rule waiting for Lamp");
            await t.Set("gate=1");
            await t.SignalState("Lamp", "active");
            await t.Set("stop-gate=1");
            await t.SignalState("Latch", "inactive");
            await t.Set("Continue");
            await t.Clicks("Continue", "Play again", "OK", "Start");
            await t.Set("stop-gate=0");
            await t.SignalState("Pulse", "active");
            await t.SignalState("Latch", "active");
        }, Background: true),
        new("TX-04-timer", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.SignalState("Timer text", "active", "27");
            await t.Set("seconds=12");
            await t.SignalState("Timer text", "active", "12");
            await t.Set("Missing timer");
            await t.SignalState("Timer text", "inactive");
            await t.Set("Voting");
            await t.SignalState("Timer text", "active", "Voting 12");
            await t.NoClicks(500);
        }),
        new("GAME-01", "Start", async t =>
        {
            await t.Clicks("Start", "discussion-target");
            await t.Set("Missing timer");
            await t.NoClicks(400);
            await t.Set("Voting");
            await t.Phase("Voting");
            await t.Set("Continue");
            await t.Clicks("Continue", "Play again", "OK", "Start");
        }),
        new("GAME-02", "Start", async t =>
        {
            await t.Clicks("Start", "discussion-target");
            await t.Set("Voting");
            await t.Clicks("slot2");
        }),
        new("GAME-02-hand", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.Set("Voting");
            await t.Clicks("slot1");
        }),
        new("PIPE-01", "Start", async t =>
        {
            await t.Clicks("Start");
            await Session.Wait(() => t.Log.Events.Any(item => item.Scan?.Stage == "Trong trận"), "in-match scan");
            await t.Stop();
            await t.NoClicks(300);
        }, Background: true),
        new("CAP-01-base", "Custom", async t => await t.Clicks("Custom", "Create", "Start")),
        new("CAP-01-scaled", "Custom", async t => await t.Clicks("Custom", "Create", "Start"), Scale: 75),
        new("CAP-01-covered", "Custom", async t => await t.Clicks("Custom", "Create", "Start"), Background: true),
        new("CAP-01-scaled-covered", "Custom", async t => await t.Clicks("Custom", "Create", "Start"),
            Background: true, Scale: 75),
        new("CAP-02-plain", "Plain custom", async t =>
        {
            await t.NoClicks(2000);
            await t.Set("Custom");
            await t.Clicks("Custom", "Create", "Start");
        }, Background: true, Scale: 75),
        new("IDE-01-preview", "Custom", async t =>
        {
            var region = await t.Probe(new { kind = "region", row = 1, region = "button" });
            var bounds = Rectangle.Inflate(Fixture.Primary, 12, 12);
            var width = region.GetProperty("width").GetInt32();
            var height = region.GetProperty("height").GetInt32();
            if (region.GetProperty("type").GetString() != "REGION_PREVIEW" || width != bounds.Width || height != bounds.Height
                || region.GetProperty("x").GetInt32() != bounds.X || region.GetProperty("y").GetInt32() != bounds.Y)
                throw new InvalidOperationException("Preview did not use the configured client rectangle.");
            var pixels = Convert.FromBase64String(region.GetProperty("pixels").GetString()!);
            var offset = (15 * width + 15) * 4;
            if (pixels.Length != width * height * 4 || pixels[offset] != 128 || pixels[offset + 1] != 128 || pixels[offset + 2] != 0)
                throw new InvalidOperationException("Preview did not capture the fixture's teal pixels.");
            var recognition = await t.Probe(new { kind = "step", row = 2, execute = false });
            if (!recognition.GetProperty("matched").GetBoolean())
                throw new InvalidOperationException("Quét thử did not recognize the exact fixture.");
            await t.NoClicks(400);
            await t.Probe(new { kind = "step", row = 2, execute = true });
            await t.Clicks("Custom");
            await t.NoClicks(300);
        }, Background: true, InspectorOnly: true),
        new("ASSET-END-fallback", "Continue", CheckEndAssets, Assets: true),
        new("ASSET-END-heading", "Continue", CheckEndAssets, Assets: true, Heading: true),
        new("ASSET-WOLF", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.Signal("Sói");
            await t.Chat("1", "2");
        }, Assets: true),
        new("ASSET-ROLE-CARD", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.Set("Role card");
            await t.Signal("Thẻ vai Sói");
            await t.Set("Couple discussion");
            await t.Signal("In Game");
            await t.Group("Sói");
        }, Assets: true, HoldStart: true),
        new("ASSET-COUPLE", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.Set("Couple discussion");
            await t.Chat("2");
        }, Assets: true, HoldStart: true),
        new("ASSET-VOTE", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.Set("Voting hand");
            await t.Clicks("slot2");
            await t.Set("Voting confirmed");
            await t.NoClicks(2200);
            await t.Set("Voting hand");
            await t.NoClicks(900);
        }, Assets: true, HoldStart: true),
        new("ASSET-VOTE-HAND", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.Set("Voting hidden digit");
            await t.Clicks("slot2");
        }, Assets: true, HoldStart: true),
        new("ASSET-VOTE-SCREENSHOT", "Start", async t =>
        {
            await t.Clicks("Start");
            await t.Set("Voting real");
            await t.Clicks("slot1");
        }, Assets: true, HoldStart: true)
    ];

    private static async Task CheckEndAssets(Session test)
    {
        await test.Clicks("Continue");
        await test.Signal("End Game");
        await test.Clicks("Play again", "OK");
    }

    private static async Task<int> Run(string? selected)
    {
        if (selected == "PIPE-02-watchdog")
            return await CheckWatchdog() ? 0 : 1;
        if (selected == "REPORT-QUEUE")
        {
            await CheckReportQueue();
            return 0;
        }
        var cases = Cases().Where(c => selected is null ? !c.Assets
            : c.Id == selected || c.Id.StartsWith(selected + "-", StringComparison.Ordinal))
            .Where(c => c.Id != "ASSET-VOTE-SCREENSHOT"
                || !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("WOLVESVILLE_TEST_VOTE_IMAGE"))).ToArray();
        var checkCrash = selected is null or "PIPE-01" or "PIPE-01-crash";
        if (cases.Length == 0 && !checkCrash)
        {
            Console.Error.WriteLine($"Unknown case: {selected}");
            return 2;
        }
        var root = Path.Combine(Path.GetTempPath(), "WolvesvilleBaseline", Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        Console.WriteLine($"Artifacts: {root}");
        var failed = 0;
        var launchBlocked = false;
        foreach (var test in cases)
        {
            var profile = Path.Combine(root, test.Id);
            CreateProfile(profile, test);
            using var log = new TraceLog(profile);
            try
            {
                await using var session = new Session(test, profile, log);
                await session.Start();
                await test.Check(session);
                await session.Stop();
                log.Write("pass", test.Id);
                Console.WriteLine($"PASS {test.Id}");
            }
            catch (Exception error)
            {
                var blocked = !log.Connected;
                log.Write(blocked ? "blocked" : "fail", error.ToString());
                Console.WriteLine($"{(blocked ? "BLOCKED" : "FAIL")} {test.Id}: {error.Message}");
                failed++;
                if (blocked && error is System.ComponentModel.Win32Exception)
                {
                    launchBlocked = true;
                    break;
                }
            }
        }
        if (checkCrash && !launchBlocked && !await CheckHostCrash(Path.Combine(root, "PIPE-01-crash")))
            failed++;
        return failed == 0 ? 0 : 1;
    }

    private static async Task<bool> CheckWatchdog()
    {
        var directory = PipeServerManager.FindProjectRoot()
            ?? throw new DirectoryNotFoundException("Wolvesville runtime not found.");
        var executable = PipeServerManager.FindAutoHotkey(directory);
        var session = Guid.NewGuid().ToString("N");
        var pipeName = $"WolvesvilleStudio-{session}";
        using var server = new NamedPipeServerStream(pipeName, PipeDirection.InOut, 1,
            PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
        var launch = new ProcessStartInfo(executable) { WorkingDirectory = directory };
        launch.ArgumentList.Add("/ErrorStdOut");
        launch.ArgumentList.Add(PipeServerManager.EngineScript(directory));
        launch.ArgumentList.Add(pipeName);
        launch.ArgumentList.Add(Environment.ProcessId.ToString(CultureInfo.InvariantCulture));
        launch.Environment["WOLVESVILLE_STUDIO_JSON"] = "1";
        launch.Environment["WOLVESVILLE_RESOURCES"] = Path.GetTempPath();
        using var worker = Process.Start(launch) ?? throw new IOException("AutoHotkey did not start.");
        try
        {
            using var connect = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            await server.WaitForConnectionAsync(connect.Token);
            using var reader = new StreamReader(server, leaveOpen: true);
            using var writer = new StreamWriter(server, new System.Text.UTF8Encoding(false), leaveOpen: true) { NewLine = "\n", AutoFlush = true };
            using var hello = JsonDocument.Parse((await reader.ReadLineAsync(connect.Token))!);
            if (hello.RootElement.GetProperty("body").GetProperty("pid").GetInt32() != worker.Id)
                throw new IOException("Wrong watchdog worker PID.");
            await writer.WriteLineAsync(JsonSerializer.Serialize(new { v = 1, type = "READY", sessionId = session,
                id = Guid.NewGuid().ToString("N"), body = new { heartbeatMs = 1000, watchdogMs = 5000 } }));
            using var ready = JsonDocument.Parse((await reader.ReadLineAsync(connect.Token))!);
            using var ping = JsonDocument.Parse((await reader.ReadLineAsync(connect.Token))!);
            if (ready.RootElement.GetProperty("type").GetString() != "ACK"
                || ping.RootElement.GetProperty("type").GetString() != "HEARTBEAT")
                throw new IOException("Watchdog probe did not establish a live session.");
            var elapsed = Stopwatch.StartNew();
            using var wait = new CancellationTokenSource(TimeSpan.FromSeconds(7));
            await worker.WaitForExitAsync(wait.Token);
            Console.WriteLine($"PASS PIPE-02-watchdog: worker exited after {elapsed.ElapsedMilliseconds} ms without heartbeat acknowledgement.");
            return true;
        }
        catch (OperationCanceledException)
        {
            Console.WriteLine("FAIL PIPE-02-watchdog: worker remained alive after the live host stopped replying.");
            return false;
        }
        finally
        {
            if (!worker.HasExited)
                worker.Kill();
            await worker.WaitForExitAsync();
        }
    }

    private static ProcessStartInfo LaunchSelf(params string[] args)
    {
        var launch = new ProcessStartInfo(Environment.ProcessPath!) { UseShellExecute = false };
        if (Path.GetFileNameWithoutExtension(launch.FileName).Equals("dotnet", StringComparison.OrdinalIgnoreCase))
            launch.ArgumentList.Add(typeof(Program).Assembly.Location);
        foreach (var argument in args)
            launch.ArgumentList.Add(argument);
        return launch;
    }

    private static async Task RunCrashHost(string profile)
    {
        var test = Cases().Single(item => item.Id == "PIPE-01");
        using var log = new TraceLog(profile);
        await using var session = new Session(test, profile, log);
        await session.Start();
        await session.Clicks("Start");
        var marker = Path.Combine(profile, "worker.pid");
        await File.WriteAllTextAsync(marker + ".tmp", session.WorkerPid.ToString(CultureInfo.InvariantCulture));
        File.Move(marker + ".tmp", marker);
        await Task.Delay(Timeout.InfiniteTimeSpan);
    }

    private static async Task<bool> CheckHostCrash(string profile)
    {
        var test = Cases().Single(item => item.Id == "PIPE-01");
        CreateProfile(profile, test);
        using var host = Process.Start(LaunchSelf("--crash-host", profile))
            ?? throw new IOException("Could not start isolated crash-test host.");
        try
        {
            var marker = Path.Combine(profile, "worker.pid");
            await Session.Wait(() => host.HasExited || File.Exists(marker), "worker PID from crash-test host");
            if (host.HasExited)
                throw new IOException($"Crash-test host exited early ({host.ExitCode}).");
            using var engine = Process.GetProcessById(int.Parse(await File.ReadAllTextAsync(marker), CultureInfo.InvariantCulture));
            var observed = Stopwatch.StartNew();
            host.Kill();
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            await host.WaitForExitAsync(timeout.Token);
            await engine.WaitForExitAsync(timeout.Token);
            await File.WriteAllTextAsync(Path.Combine(profile, "result.json"),
                JsonSerializer.Serialize(new { host = host.Id, worker = engine.Id, exitMs = observed.ElapsedMilliseconds }));
            Console.WriteLine($"PASS PIPE-01-crash: worker {engine.Id} exited within {observed.ElapsedMilliseconds} ms");
            return true;
        }
        catch (Exception error)
        {
            await File.WriteAllTextAsync(Path.Combine(profile, "result.json"),
                JsonSerializer.Serialize(new { error = error.Message }));
            Console.WriteLine($"FAIL PIPE-01-crash: {error.Message}");
            return false;
        }
        finally
        {
            if (!host.HasExited)
                host.Kill();
            await host.WaitForExitAsync();
        }
    }

    private static void CreateProfile(string profile, TestCase test)
    {
        if (test.Assets)
        {
            AssetScene.CopyProfile(profile);
            return;
        }
        var resources = Directory.CreateDirectory(Path.Combine(profile, "Resources")).FullName;
        Fixture.WriteSamples(resources);
        var regions = new Dictionary<string, object>();
        void Add(string key, Rectangle area) => regions[key] = new { x = area.X, y = area.Y, w = area.Width, h = area.Height,
            clientW = Fixture.ReferenceSize.Width, clientH = Fixture.ReferenceSize.Height };
        Add("button", Rectangle.Inflate(Fixture.Primary, 12, 12));
        Add("gate", Fixture.Gate);
        Add("stop-gate", Fixture.StopGate);
        Add("role", Fixture.Role);
        Add("phase", Fixture.Phase);
        if (test.MatchReport)
        {
            Add("own-role", Fixture.ReportRole);
            Add("result-title", Fixture.ReportTitle);
        }
        Add("discussion-target", Fixture.KeyTarget);
        for (var i = 0; i < Fixture.Slots.Length; i++)
        {
            Add($"slot{i + 1}", Fixture.Slots[i]);
            Add($"vote{i + 1}", Fixture.VoteRegion(i));
            Add($"hand{i + 1}", Fixture.HandRegion(i));
        }
        var setup = Fixture.Screens.Select((label, i) => new
        {
            label, file = Fixture.ResourceName(label), stage = i < 3 ? 1 : i == 3 ? 2 : 3,
            source = 1, group = test.Gate && i == 3 ? "Start-child" : "", wait = 0,
            region = "button", pattern = "", receive = test.Gate && i == 3 ? "Start-ready"
                : test.GateContinue && i == 4 ? "End-ready" : ""
        });
        object Group(string name, string parent, params string[] receives) => new
        {
            name, enabled = 1, parent, receives, receiveMode = receives.Length == 0 ? 3 : 2
        };
        object Transmit(string name, string region, string text, int mode = 1, string stop = "") => new
        {
            name, owner = "", source = 1, region, value = Fixture.ResourceName(text), mode, stop
        };
        object Condition(int kind, string region, string value) => new { kind, region, value, enabled = 1, gate = "" };
        object Rule(string name, string target, string group, params object[] conditions) => new
        {
            id = $"rule-{Guid.NewGuid():N}", name, mode = 1, target, after = "", once = 1, skill = 0,
            opening = 0, exclude = 0, group, action = 1, enabled = 1, conditions
        };
        var rules = new List<object>();
        if (test.Id is "GAME-01" or "GAME-02")
            rules.Add(Rule("Discussion action", "discussion-target", "Wolf", Condition(6, "", "Discussion")));
        if (test.Id == "GAME-02")
            rules.Add(Rule("Vote highest", "auto", "", Condition(6, "", "Voting"), Condition(8, "vote*", "Voting")));
        if (test.Id == "GAME-02-hand")
            rules.Add(Rule("Vote highest hand", "auto", "", Condition(6, "", "Voting"), Condition(8, "hand*", "hand")));
        if (test.Id == "AUTHOR-01-roundtrip")
            rules.Add(AuthoringRule());
        var groups = new List<object> { Group("Start-parent", "", "Start-ready"), Group("Start-child", "Start-parent"),
            Group("Wolf", "", "Wolf-role") };
        var transmits = new List<object> { Transmit("Start-ready", "gate", "READY"), Transmit("End-ready", "gate", "READY"),
            Transmit("Wolf-role", "role", "WOLF") };
        if (test.Id == "TX-03-modes")
        {
            groups.Add(Group("All", "", "Lamp", "Latch"));
            groups.Add(new { name = "Either", enabled = 1, parent = "", receives = new[] { "Lamp", "Latch" }, receiveMode = 1 });
            rules.Add(Rule("Wait for both", "discussion-target", "All", Condition(6, "", "Night")));
            transmits.Add(Transmit("Lamp", "gate", "READY"));
            transmits.Add(Transmit("Latch", "gate", "READY", 2, "Release"));
            transmits.Add(Transmit("Pulse", "gate", "READY", 3));
            transmits.Add(Transmit("Release", "stop-gate", "READY"));
        }
        if (test.Id == "TX-04-timer")
            transmits.Add(new { name = "Timer text", owner = "", source = 2, region = "phase", value = @"i)^\s*(Discussion|Voting)\s+\d+\s*s\s*$",
                mode = 1, stop = "" });
        var scenario = new
        {
            format = test.Id == "AUTHOR-01-roundtrip" ? "studio-compat-1" : "studio-compat-2",
            scan = new { interval = 200, tolerance = 8, phaseRegion = "phase", timeRegion = "", background = test.Background ? 1 : 0 },
            regions, setup,
            groups, transmits,
            rules
        };
        File.WriteAllText(Path.Combine(profile, "Wolvesville.Studio.json"),
            JsonSerializer.Serialize(new { revision = 1, scenario }, new JsonSerializerOptions { WriteIndented = true }));
    }

    private static int CheckFixtures()
    {
        var root = Path.Combine(Path.GetTempPath(), "WolvesvilleBaseline", Guid.NewGuid().ToString("N"));
        foreach (var test in Cases().Where(c => !c.Assets))
        {
            var profile = Path.Combine(root, test.Id);
            CreateProfile(profile, test);
            var directory = Path.Combine(profile, "Resources");
            foreach (var name in Fixture.Screens.Append("READY").Append("WOLF"))
            {
                using var sample = new Bitmap(Path.Combine(directory, Fixture.ResourceName(name)));
                if (sample.Width <= 0 || sample.Height <= 0)
                    throw new InvalidDataException(name);
            }
            var envelope = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(Path.Combine(profile, "Wolvesville.Studio.json")))!;
            var scenario = envelope["scenario"]!.AsObject();
            ScenarioPrograms.ToStorage(ScenarioPrograms.ToRuntime(scenario));
        }
        Console.WriteLine($"Generated and parsed {Cases().Count(c => !c.Assets)} fixture profiles: {root}");
        return 0;
    }

    private static int CheckAssetFixtures()
    {
        var root = Path.Combine(Path.GetTempPath(), "WolvesvilleBaseline", Guid.NewGuid().ToString("N"));
        AssetScene.CopyProfile(root);
        using var scene = new AssetScene(root, true);
        string[] screens = ["Start", "Discussion", "Couple discussion", "Voting", "Voting hand", "Role card", "Continue", "Play again", "OK"];
        foreach (var screen in screens)
            scene.SaveFrame(root, screen);
        Console.WriteLine($"Rendered {screens.Length} frames from the isolated profile ({scene.Size.Width}×{scene.Size.Height}): {root}");
        return 0;
    }

    private sealed class TraceLog : IDisposable
    {
        private readonly Stopwatch clock = Stopwatch.StartNew();
        private readonly StreamWriter writer;
        internal bool Connected { get; set; }
        internal ConcurrentQueue<ScenarioAdapter.RuntimeEvent> Events { get; } = new();
        internal ConcurrentQueue<string> ReadyReports { get; } = new();
        internal ConcurrentQueue<(string MatchId, string Result)> MatchOutcomes { get; } = new();

        internal TraceLog(string directory) =>
            writer = new StreamWriter(Path.Combine(directory, "trace.jsonl")) { AutoFlush = true };

        internal void Write(string kind, object value)
        {
            lock (writer)
                writer.WriteLine(JsonSerializer.Serialize(new { elapsedMs = clock.ElapsedMilliseconds, kind, value }));
        }

        internal void Receive(JsonElement item)
        {
            Write("pipe", item);
            var type = item.GetProperty("type").GetString();
            if (type == "EVENT_MATCH_REPORT_READY")
                ReadyReports.Enqueue(item.GetProperty("body").GetProperty("reportId").GetString()!);
            if (type == "EVENT_MATCH_OVERVIEW")
            {
                var body = item.GetProperty("body");
                MatchOutcomes.Enqueue((body.GetProperty("matchId").GetString()!, body.GetProperty("result").GetString()!));
            }
            if (type is "EVENT_TX_UPDATE" or "EVENT_BLOCK_ACTIVE" or "EVENT_RUN_STATE" or
                "EVENT_RECOGNITION_DIAGNOSTIC" or "EVENT_GROUP_UPDATE" or "EVENT_SCAN_PROGRESS")
                Events.Enqueue(ScenarioAdapter.DecodeEvent(item));
        }

        public void Dispose()
        {
            lock (writer)
                writer.Dispose();
        }
    }

    private sealed class Session(TestCase test, string profile, TraceLog log) : IAsyncDisposable
    {
        private Process? fixture;
        private PipeServerManager? worker;
        private bool stopped;
        private readonly ConcurrentQueue<string> clicks = new();
        private readonly ConcurrentQueue<string> chat = new();
        private readonly ConcurrentQueue<string> settings = new();
        private readonly TaskCompletionSource<string> hwnd = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private int observedClicks;
        private int observedChat;
        internal TraceLog Log => log;
        internal string Reports => Path.Combine(profile, "Reports");
        internal int WorkerPid => EngineProcess(worker!).Id;

        [UnsafeAccessor(UnsafeAccessorKind.Field, Name = "engine")]
        private static extern ref Process EngineProcess(PipeServerManager manager);

        internal async Task Start()
        {
            var title = $"Wolvesville Baseline {Guid.NewGuid():N}";
            var launch = LaunchSelf("--fixture", title, test.Initial, test.Scale.ToString(),
                test.HoldStart ? "1" : "0", "0");
            if (test.Assets)
            {
                launch.ArgumentList.Add(profile);
                launch.ArgumentList.Add(test.Heading ? "1" : "0");
            }
            else
                launch.ArgumentList.Add(profile);
            if (test.MatchReport)
                launch.Environment["WOLVESVILLE_TEST_REPORTS"] = Reports;
            launch.RedirectStandardInput = true;
            launch.RedirectStandardOutput = true;
            fixture = Process.Start(launch) ?? throw new IOException("Fixture did not start.");
            fixture.OutputDataReceived += OnFixture;
            fixture.BeginOutputReadLine();
            var handle = await hwnd.Task.WaitAsync(TimeSpan.FromSeconds(8));
            worker = await PipeServerManager.StartAsync(profile, reportDirectory: test.MatchReport ? Reports : null);
            worker.EventReceived += log.Receive;
            log.Connected = true;
            var view = await Control("refresh");
            var windows = view.OfKind("row").Where(row => row.Text("tableId") == "windows")
                .Select(row => row.Values("cells").ToArray()).ToArray();
            var expectedHandle = $"0x{long.Parse(handle, CultureInfo.InvariantCulture):X}";
            var row = Array.FindIndex(windows, candidate => candidate.Length >= 4
                && candidate[1] == title && candidate[3] == expectedHandle) + 1;
            if (row == 0)
                throw new InvalidOperationException("Fixture HWND not found in Studio; no window was bound.");
            var binding = (await Control("bind", row.ToString(CultureInfo.InvariantCulture))).State.BoundTarget;
            if (!binding.EndsWith($" {expectedHandle} — {title}", StringComparison.Ordinal))
                throw new InvalidOperationException("Studio did not confirm the fixture binding; no macro was started.");
            if (test.Background)
                await Set("cover");
            if (test.HoldContinue)
                await Set("hold-continue");
            worker.GrantForeground();
            if (test.MatchReport)
                await Send("CONFIGURE_MATCH_REPORTS", new { enabled = true });
            if (!test.InspectorOnly)
                await Control("start");
        }

        private void OnFixture(object sender, DataReceivedEventArgs args)
        {
            if (args.Data is null)
                return;
            using var document = JsonDocument.Parse(args.Data);
            var item = document.RootElement;
            log.Write("fixture", item);
            var value = item.GetProperty("value").GetString()!;
            switch (item.GetProperty("kind").GetString())
            {
                case "ready": hwnd.TrySetResult(value); break;
                case "set": settings.Enqueue(value); break;
                case "click": clicks.Enqueue(value); break;
                case "chat" when !value.Equals("M", StringComparison.OrdinalIgnoreCase): chat.Enqueue(value); break;
            }
        }

        private async Task<ScenarioAdapter.AuthoringView> Control(string action, string row = "0")
        {
            log.Write("command", new { action, row });
            return await worker!.RequestSnapshotAsync(new ScenarioAdapter.Request([["do", "control", action, row]]));
        }

        internal string Profile => profile;

        internal Task<ScenarioAdapter.AuthoringView> Authoring(params string[][] rows) =>
            worker!.RequestSnapshotAsync(new ScenarioAdapter.Request(rows));

        internal Task<ScenarioAdapter.AuthoringView> SaveProgram(JsonElement program) =>
            worker!.RequestSnapshotAsync(new ScenarioAdapter.Request([["do", "program", "save", "1"]], program));

        internal async Task<JsonElement> Send(string type, object body)
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            return await worker!.SendAsync(type, body, timeout.Token);
        }

        internal async Task Set(string state)
        {
            log.Write("set", state);
            await fixture!.StandardInput.WriteLineAsync(state);
            await fixture.StandardInput.FlushAsync();
            await Wait(() => settings.TryDequeue(out var applied) && applied == state, $"fixture {state}");
        }

        internal async Task Clicks(params string[] expected)
        {
            foreach (var target in expected)
            {
                var index = observedClicks++;
                await Wait(() => clicks.Count > index, $"click {target}");
                var actual = clicks.ToArray()[index];
                if (actual != target)
                    throw new InvalidOperationException($"Click {index + 1}: expected {target}; got {actual}.");
            }
        }

        internal async Task NoClicks(int milliseconds)
        {
            await Task.Delay(milliseconds);
            if (clicks.Count != observedClicks)
                throw new InvalidOperationException($"Unexpected click: {clicks.ToArray()[observedClicks]}.");
        }

        internal Task Signal(string name) => Wait(() => log.Events.Any(item => item.Type == "EVENT_TX_UPDATE"
            && item.Key == name && item.State == "active"), $"{name} active");

        internal Task SignalState(string name, string state, string? contains = null) => Wait(() =>
        {
            var signal = log.Events.LastOrDefault(item => item.Type == "EVENT_TX_UPDATE" && item.Key == name);
            return signal?.State == state && (contains is null || signal.Detail?.Contains(contains, StringComparison.Ordinal) == true);
        }, $"signal {name} {state} {contains}");

        internal Task Group(string name) => Wait(() => log.Events.LastOrDefault(item => item.Type == "EVENT_GROUP_UPDATE"
            && item.Key == name)?.State == "active", $"group {name} active");

        internal async Task Chat(params string[] expected)
        {
            foreach (var message in expected)
            {
                var index = observedChat++;
                await Wait(() => chat.Count > index, $"chat line {message}");
                var actual = chat.ToArray()[index];
                if (actual != message)
                    throw new InvalidOperationException($"Chat line {index + 1}: expected {message}; got {actual}.");
            }
        }

        internal async Task Phase(string phase)
        {
            var end = Stopwatch.StartNew();
            while (end.Elapsed < TimeSpan.FromSeconds(10))
            {
                var state = await Authoring(["state"]);
                var detail = state.State.LiveStatus;
                log.Write("phase-snapshot", detail);
                if (detail.Contains("Timer " + phase, StringComparison.OrdinalIgnoreCase))
                    return;
                await Task.Delay(250);
            }
            throw new TimeoutException($"Timed out waiting for phase {phase}.");
        }

        internal static async Task Wait(Func<bool> condition, string description)
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            try
            {
                while (!condition())
                    await Task.Delay(50, timeout.Token);
            }
            catch (OperationCanceledException)
            {
                throw new TimeoutException($"Timed out waiting for {description}.");
            }
        }

        internal async Task Stop()
        {
            if (stopped || test.InspectorOnly)
                return;
            await Control("stop");
            await Wait(() => log.Events.Any(item => item.Type == "EVENT_RUN_STATE" && item.State == "idle"),
                "runtime idle");
            stopped = true;
        }

        internal async Task<JsonElement> Probe(object body)
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            return await worker!.SendAsync("TEST_BLOCK", body, timeout.Token);
        }

        public async ValueTask DisposeAsync()
        {
            if (worker is not null)
            {
                worker.EventReceived -= log.Receive;
                worker.Dispose();
            }
            if (fixture is not null)
            {
                fixture.StandardInput.Close();
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(3));
                try { await fixture.WaitForExitAsync(timeout.Token); }
                catch (OperationCanceledException)
                {
                    if (!fixture.HasExited)
                        fixture.Kill();
                    await fixture.WaitForExitAsync();
                }
                fixture.WaitForExit();
                fixture.Dispose();
            }
        }
    }
}
