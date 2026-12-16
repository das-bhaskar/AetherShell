// Stand-in for ngrok.exe and cloudflared.exe in the launcher smoke test (Windows).
// Same behaviour as fake_tunnel.py; compiled under both names by smoke.py.
using System;
using System.IO;
using System.Threading;

class FakeTunnel
{
    static int Main(string[] args)
    {
        string name = Path.GetFileNameWithoutExtension(Environment.GetCommandLineArgs()[0]).ToLowerInvariant();
        if (name == "ngrok" && args.Length >= 2 && args[0] == "config" && args[1] == "check")
        {
            string cfg = Environment.GetEnvironmentVariable("FAKE_NGROK_CFG");
            if (!String.IsNullOrEmpty(cfg)) { Console.WriteLine("Valid configuration file at " + cfg); return 0; }
            Console.WriteLine("ERROR: no configuration file");
            return 1;
        }
        if (name == "ngrok")
        {
            if (Environment.GetEnvironmentVariable("FAKE_NGROK_SILENT") == null)
                Console.WriteLine("t=0 lvl=info msg=\"started tunnel\" obj=tunnels name=command_line " +
                                  "addr=http://localhost:8080 url=http://fakeabc123.ngrok-free.app");
        }
        else if (Environment.GetEnvironmentVariable("FAKE_CF_SILENT") == null)
        {
            Console.WriteLine("2026-01-01T00:00:00Z INF |  https://fake-quiet-test-words.trycloudflare.com  |");
        }
        Console.Out.Flush();
        Thread.Sleep(3600 * 1000);
        return 0;
    }
}
