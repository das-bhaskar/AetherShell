#include <nds.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <string>
#include <vector>
#include "config.h"
#include "network.h"

#define COLOR_WHITE 0xFFFF
#define COLOR_BLACK 0x8000

// The top screen is 32 columns by 24 rows of text. Lines are kept to 31
// columns, so writing one never wraps or scrolls the screen.
static const int LINE_WIDTH = 31;
static const int ROW_SERVER = 3;
static const int ROW_WIFI = 4;
static const int ROW_SESSION = 5;
static const int ROW_POINTS = 6;
static const int ROW_STATUS = 14;
static const int ROW_LAST = 23;

// The hub accepts frames of up to 128 KB. A point takes at most 8 bytes
// ("255,255;"), so this many points always fit.
static const size_t MAX_POINTS = 16000;
static const Point PEN_LIFT = {255, 255};

static const int SECONDS = 60; // frames
static const int WIFI_TIMEOUT = 30 * SECONDS;
static const int REQUEST_TIMEOUT = 15 * SECONDS;
// The hub waits up to 60 seconds for the worker to render the animation.
static const int DONE_TIMEOUT = 75 * SECONDS;
// How long a short confirmation stays on screen. Errors stay until replaced.
static const int NOTICE_FRAMES = 4 * SECONDS;

static PrintConsole *topScreen;
static u16 *canvasMemory;
static AppConfig config;
static std::vector<Point> currentFramePath;
static bool isDrawing = false;
static bool frameFullShown = false;
static std::string sessionId;
static int framesSent = 0;
static std::string statusText;
static int statusFrames = 0; // frames left to show the status; 0 = until replaced

// ---------------------------------------------------------------------------
// Screens
// ---------------------------------------------------------------------------

static void setupTopScreen()
{
    // Force Main Engine (Console) to Top, Sub Engine (Drawing) to Bottom
    lcdMainOnTop();

    videoSetMode(MODE_0_2D);
    vramSetBankA(VRAM_A_MAIN_BG);
    topScreen = consoleInit(NULL, 0, BgType_Text4bpp, BgSize_T_256x256, 31, 0, true, true);
}

static void clearCanvas()
{
    for (int i = 0; i < 256 * 192; i++)
        canvasMemory[i] = COLOR_WHITE;
}

static void drawThickBrush(int x, int y);

// The bottom screen shows either the drawing canvas or the keyboard. Both use
// background 3 of the sub engine and the same VRAM, so only one exists at a
// time. The sub engine's mode is set before bgInitSub, which configures the
// layer for the mode it finds.
static void showCanvas()
{
    videoSetModeSub(MODE_5_2D);
    vramSetBankC(VRAM_C_SUB_BG);
    int bgId = bgInitSub(3, BgType_Bmp16, BgSize_B16_256x256, 0, 0);
    canvasMemory = (u16 *)bgGetGfxPtr(bgId);

    // The keyboard's graphics overwrote the canvas: draw the frame again.
    clearCanvas();
    for (const Point &p : currentFramePath)
        if (p.x != PEN_LIFT.x || p.y != PEN_LIFT.y)
            drawThickBrush(p.x, p.y);
}

static void showKeyboard()
{
    videoSetModeSub(MODE_0_2D);
    vramSetBankC(VRAM_C_SUB_BG);
    keyboardDemoInit();
    keyboardShow();
}

// The area the brush can draw in: a 5x5 brush centred here stays on screen.
static bool onCanvas(int x, int y)
{
    return x >= 3 && y >= 3 && x <= 252 && y <= 188;
}

static void drawThickBrush(int x, int y)
{
    for (int i = -2; i <= 2; i++)
        for (int j = -2; j <= 2; j++)
            canvasMemory[(y + i) * 256 + (x + j)] = COLOR_BLACK;
}

// Writes one line of the top screen, replacing what was there.
static void printLine(int row, const char *format, ...)
{
    char text[128];
    va_list args;
    va_start(args, format);
    vsnprintf(text, sizeof(text), format, args);
    va_end(args);

    char line[LINE_WIDTH + 1];
    snprintf(line, sizeof(line), "%-*.*s", LINE_WIDTH, LINE_WIDTH, text);
    topScreen->cursorX = 0;
    topScreen->cursorY = row;
    fputs(line, stdout);
    fflush(stdout);
}

static void drawStatus()
{
    // Word-wrap the status into the rows below the controls. "\n" starts a new line.
    const int width = LINE_WIDTH - 2;
    int row = ROW_STATUS;
    size_t pos = 0;
    while (row <= ROW_LAST && pos < statusText.size())
    {
        size_t newline = statusText.find('\n', pos);
        size_t end = newline == std::string::npos ? statusText.size() : newline;
        if (end - pos > (size_t)width)
        {
            size_t space = statusText.rfind(' ', pos + width);
            end = (space != std::string::npos && space > pos) ? space : pos + width;
        }
        printLine(row++, "  %s", statusText.substr(pos, end - pos).c_str());
        pos = end;
        if (pos < statusText.size() && (statusText[pos] == ' ' || statusText[pos] == '\n'))
            pos++;
    }
    while (row <= ROW_LAST)
        printLine(row++, "");
}

// Shows a message under the controls. With `frames`, it disappears after that
// many frames; without, it stays until the next message.
static void setStatus(const std::string &text, int frames = 0)
{
    statusText = text;
    statusFrames = frames;
    drawStatus();
}

static void drawServer()
{
    // A host too long for the line is cut short with "...", so that the
    // visible part is not mistaken for the whole name.
    const size_t room = LINE_WIDTH - 11;
    std::string host = config.host.empty() ? "-" : config.host;
    if (host.size() > room)
        host = host.substr(0, room - 3) + "...";
    printLine(ROW_SERVER, "  Server:  %s", host.c_str());
}

static void drawWifi()
{
    printLine(ROW_WIFI, "  Wi-Fi:   %s", wifiConnected() ? "connected" : "not connected");
}

static void drawSession()
{
    if (sessionId.empty())
        printLine(ROW_SESSION, "  Session: none, press Y");
    else
        printLine(ROW_SESSION, "  Session: %s Frames: %d", sessionId.c_str(), framesSent);
}

static void drawPoints()
{
    printLine(ROW_POINTS, "  Points:  %d", (int)currentFramePath.size());
}

static void drawScreen()
{
    consoleClear();
    printLine(0, "  =========================");
    printLine(1, "        AETHERSHELL");
    printLine(2, "  =========================");
    drawServer();
    drawWifi();
    drawSession();
    drawPoints();
    printLine(8, "  (Y)     Start a new session");
    printLine(9, "  (A)     Send frame and clear");
    printLine(10, "  (X)     Finish and animate");
    printLine(11, "  (START) Reconnect Wi-Fi");
    printLine(12, "  (SELECT) Change server or key");
    drawStatus();
}

// Shows a problem that the app cannot continue past, and stops.
static void halt(const std::string &text)
{
    setStatus(text);
    while (1)
        swiWaitForVBlank();
}

// ---------------------------------------------------------------------------
// The hub's address and key
// ---------------------------------------------------------------------------

// The suffix that a short code is completed with: the saved host from its first
// dot, such as ".ngrok-free.app". Empty if there is no saved host.
static std::string hostSuffix()
{
    size_t dot = config.host.find('.');
    return dot == std::string::npos ? "" : config.host.substr(dot);
}

// Turns what was typed into a hostname: a short code gets the saved suffix,
// anything with a dot is used as it is. Returns "" with `error` set if the
// result is not a hostname.
static std::string completeHost(const std::string &typed, std::string &error)
{
    std::string host = typed;
    if (typed.find('.') == std::string::npos)
    {
        if (hostSuffix().empty())
        {
            error = "Type the full address, such as abcd-1234.ngrok-free.app.";
            return "";
        }
        host += hostSuffix();
    }
    if (!isHostname(host))
    {
        error = "That is not a valid address.";
        return "";
    }
    return host;
}

enum class Entry
{
    Host,
    Key,
};

// The saved value that Enter keeps when nothing is typed, or "".
static const std::string &savedValue(Entry entry)
{
    return entry == Entry::Host ? config.host : config.key;
}

static void showEntry(Entry entry, const std::string &typed, const std::string &problem, bool canCancel)
{
    std::string text;
    if (entry == Entry::Host)
    {
        text = "Type the hub's address";
        if (!hostSuffix().empty())
            text += ", or only the part before " + hostSuffix();
    }
    else
    {
        text = "Type the hub's key, which the launcher shows as SERVER_KEY";
    }
    text += ". Then press Enter or A.";
    if (!savedValue(entry).empty())
        text += " Enter alone keeps the saved one.";
    if (canCancel)
        text += " B: cancel.";
    // At most two lines of what was typed fit with the rest; show its end.
    std::string shown = typed.size() > 56 ? "..." + typed.substr(typed.size() - 53) : typed;
    text += "\n>" + shown + "_";
    if (!problem.empty())
        text += "\n" + problem;
    setStatus(text);
}

// Turns what was typed into the value to use, or returns "" with `error` set.
// Nothing typed keeps the saved value, if there is one.
static std::string completeEntry(Entry entry, const std::string &typed, std::string &error)
{
    if (typed.empty() && !savedValue(entry).empty())
        return savedValue(entry);
    if (entry == Entry::Host)
        return completeHost(typed, error);
    if (!isHubKey(typed))
    {
        error = "A key has 8 to 64 letters and digits.";
        return "";
    }
    return typed;
}

// Shows the keyboard until an address or a key is entered. Returns false if
// cancelled, which `canCancel` allows. The keyboard is still shown on return.
static bool typeEntry(Entry entry, std::string &value, bool canCancel)
{
    // Hostnames are letters, digits, dashes and dots; keys are letters and digits.
    const size_t maxLength = entry == Entry::Host ? 253 : 64;
    std::string typed;
    std::string problem;
    showEntry(entry, typed, problem, canCancel);
    while (1)
    {
        swiWaitForVBlank();
        scanKeys();
        int key = keyboardUpdate();
        u32 down = keysDown();

        if (key == DVK_ENTER || (down & KEY_A))
        {
            value = completeEntry(entry, typed, problem);
            if (!value.empty())
                return true;
        }
        else if ((down & KEY_B) && canCancel)
        {
            return false;
        }
        else if (key == DVK_BACKSPACE)
        {
            if (!typed.empty())
                typed.pop_back();
            problem.clear();
        }
        else if (key > 0 && typed.size() < maxLength)
        {
            // Case does not matter.
            char c = (char)key;
            if (c >= 'A' && c <= 'Z')
                c = c - 'A' + 'a';
            bool allowed = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
                           (entry == Entry::Host && (c == '-' || c == '.'));
            if (!allowed)
                continue;
            typed += c;
            problem.clear();
        }
        else
        {
            continue;
        }
        showEntry(entry, typed, problem, canCancel);
    }
}

// Asks for the address, then the key. With `onlyKey`, asks for the key alone.
// Returns false if cancelled, which `canCancel` allows.
static bool typeSettings(std::string &host, std::string &key, bool canCancel, bool onlyKey)
{
    showKeyboard();
    host = config.host;
    bool entered = (onlyKey || typeEntry(Entry::Host, host, canCancel)) && typeEntry(Entry::Key, key, canCancel);
    keyboardHide();
    showCanvas();
    return entered;
}

// Uses `host` and `key` from now on and saves them to config.txt. Returns
// false, after showing why, if they could not be saved.
static bool useSettings(const std::string &host, const std::string &key)
{
    bool changed = host != config.host;
    config.host = host;
    config.key = key;
    drawServer();
    if (changed)
    {
        // A different hub knows nothing of the session on the old one.
        sessionId.clear();
        framesSent = 0;
        drawSession();
    }
    std::string error;
    if (!saveConfig(config, error))
    {
        setStatus(error);
        return false;
    }
    setStatus("Saved the address and key to config.txt.", NOTICE_FRAMES);
    return true;
}

// At start: confirm the saved address and key, or type new ones. Returns the
// reason they could not be saved, or "".
static std::string chooseHost(bool configOk, const std::string &configError)
{
    while (1)
    {
        bool needKey = configOk && config.key.empty();
        if (needKey)
            setStatus("config.txt has no SERVER_KEY yet. Press A to type the key the launcher shows, or X to type a new address and key.");
        else if (configOk)
            setStatus("Press A to use this server, or X to type a new address or key. SELECT changes them later.");
        else
            setStatus(configError + "\nPress X to type the hub's address and key.");

        bool onlyKey;
        while (1)
        {
            swiWaitForVBlank();
            scanKeys();
            u32 down = keysDown();
            if ((down & KEY_A) && configOk)
            {
                if (!needKey)
                    return "";
                onlyKey = true;
                break;
            }
            if (down & KEY_X)
            {
                onlyKey = false;
                break;
            }
        }

        std::string host, key;
        if (typeSettings(host, key, true, onlyKey))
            return useSettings(host, key) ? "" : statusText;
    }
}

// ---------------------------------------------------------------------------
// Network actions
// ---------------------------------------------------------------------------

static bool showWifiProgress(WifiStage stage, int frames)
{
    if (frames % SECONDS == 0)
    {
        // At most 23 characters, so that the seconds still fit on the line.
        const char *what = stage == WifiStage::GettingIP    ? "Getting an IP address"
                           : stage == WifiStage::Connecting ? "Connecting"
                                                            : "Looking for a network";
        printLine(ROW_LAST, "  %s... %ds", what, frames / SECONDS);
    }
    scanKeys();
    return keysDown() & KEY_B;
}

static void connectToWifi()
{
    setStatus("Connecting to Wi-Fi using the console's saved connections. (B) stop.");
    WifiResult result = connectWifi(WIFI_TIMEOUT, showWifiProgress);
    drawWifi();
    switch (result)
    {
    case WifiResult::Connected:
        setStatus("Wi-Fi connected. Press Y to start a session.", NOTICE_FRAMES);
        break;
    case WifiResult::NoSettings:
        setStatus("Wi-Fi could not start connecting. Check that a connection is saved in the console's Internet settings, then press START.");
        break;
    case WifiResult::Failed:
        setStatus("Could not connect to any saved Wi-Fi network. Check that it is in range, then press START to try again.");
        break;
    case WifiResult::TimedOut:
        setStatus("Wi-Fi did not connect within 30 seconds. Press START to try again.");
        break;
    case WifiResult::Cancelled:
        setStatus("Stopped connecting. Press START to try again.");
        break;
    }
}

// Shows the time spent waiting for the hub.
static bool showRequestProgress(int frames)
{
    if (frames % SECONDS == 0)
        printLine(ROW_LAST, "  Waiting... %ds", frames / SECONDS);
    return false;
}

// As above, and B stops waiting.
static bool showCancellableProgress(int frames)
{
    if (frames % SECONDS == 0)
        printLine(ROW_LAST, "  Waiting... %ds   (B) stop", frames / SECONDS);
    scanKeys();
    return keysDown() & KEY_B;
}

// The value of a string field in the hub's JSON, or an empty string.
static std::string jsonString(const std::string &json, const char *key)
{
    // The key is the quoted name followed by a colon; the same text can also
    // appear as a value, as in {"status":"error","error":"..."}.
    std::string marker = std::string("\"") + key + "\"";
    size_t pos = 0;
    while (true)
    {
        pos = json.find(marker, pos);
        if (pos == std::string::npos)
            return "";
        pos = json.find_first_not_of(" \t\r\n", pos + marker.size());
        if (pos == std::string::npos)
            return "";
        if (json[pos] == ':')
            break;
    }
    pos = json.find_first_not_of(" \t\r\n", pos + 1);
    if (pos == std::string::npos || json[pos] != '"')
        return "";
    std::string value;
    for (pos++; pos < json.size() && json[pos] != '"'; pos++)
    {
        if (json[pos] == '\\' && pos + 1 < json.size())
            pos++;
        value += json[pos];
    }
    return value;
}

// The hub's explanation in an error response: the "error" field of a JSON
// body, or a short plain-text body. Empty for anything else, such as a web page.
static std::string hubMessage(const HttpResponse &r)
{
    std::string message = jsonString(r.body, "error");
    if (message.empty() && !r.body.empty() && r.body.size() <= 120 && r.body[0] != '<' && r.body[0] != '{')
        message = r.body;
    if (message.compare(0, 7, "Error: ") == 0)
        message = message.substr(7);
    return message;
}

static bool isNoSession(const HttpResponse &r)
{
    std::string message = hubMessage(r);
    return r.status == 409 && (message == "No Session" || message == "No session");
}

// Explains a failed request.
static std::string describeFailure(const HttpResponse &r)
{
    switch (r.error)
    {
    case HttpError::NoWifi:
        return "Not connected to Wi-Fi. Press START to reconnect.";
    case HttpError::Dns:
        return "Could not find " + config.host + ". Check SERVER_HOST in config.txt and that the tunnel is running.";
    case HttpError::Socket:
        return "No network connection is free. Wait a minute, then try again.";
    case HttpError::Connect:
        return "The server did not accept the connection. Check that the hub and its tunnel are running.";
    case HttpError::Send:
        return "The request could not be sent in full. Check the Wi-Fi signal and try again.";
    case HttpError::NoResponse:
        return "No answer from the hub. Check that it is running, then try again.";
    case HttpError::Cancelled:
        return "Stopped waiting.";
    case HttpError::None:
        break;
    }

    if (r.status == 401)
        return "The hub did not accept the key. Press SELECT, then Enter to keep the address, and type the key the launcher shows.";
    if (r.status == 404)
        return "The server answered 404 Not Found. If the tunnel restarted, its address changed: update SERVER_HOST in config.txt.";
    std::string message = hubMessage(r);
    if (isNoSession(r))
        return "The hub has no session. Press Y to start one.";
    if (r.status == 409 && message.find("no frames") != std::string::npos)
        return "This session has no frames yet. Draw one and press A first.";
    if (r.status == 409 && message.find("frames") != std::string::npos)
        return "This session has as many frames as it can hold. Press X to finish it, or Y to start a new one.";
    std::string text = "The hub answered " + std::to_string(r.status);
    if (!message.empty())
        text += ": " + message;
    if (text.back() != '.')
        text += ".";
    return text;
}

// Whether sending the same request again could work.
static bool worthRetrying(const HttpResponse &r)
{
    return r.error != HttpError::None || r.status >= 500;
}

static bool isSessionId(const std::string &s)
{
    if (s.size() != 8)
        return false;
    for (char c : s)
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')))
            return false;
    return true;
}

static void startSession()
{
    setStatus("Starting a new session...");
    HttpResponse r = httpRequest(config, "POST", "/session/new", "", REQUEST_TIMEOUT, showRequestProgress);
    if (r.error != HttpError::None || r.status != 200)
    {
        setStatus(describeFailure(r));
        return;
    }

    std::string id = r.body;
    while (!id.empty() && (id.back() == '\n' || id.back() == '\r' || id.back() == ' '))
        id.pop_back();
    sessionId = isSessionId(id) ? id : "current";
    framesSent = 0;
    drawSession();
    // A drawing in progress is kept: it becomes the session's first frame.
    if (currentFramePath.empty())
        setStatus("Session " + sessionId + " started. Draw the first frame, then press A.");
    else
        setStatus("Session " + sessionId + " started. Press A to send this drawing as the first frame.");
}

static void sendFrame()
{
    if (currentFramePath.empty())
    {
        setStatus("Nothing to send yet: draw something first.", NOTICE_FRAMES);
        return;
    }
    // A frame always ends with a pen lift, even if the pen is still down.
    if (isDrawing)
    {
        currentFramePath.push_back(PEN_LIFT);
        isDrawing = false;
    }

    std::string body;
    body.reserve(currentFramePath.size() * 8);
    for (const Point &p : currentFramePath)
        body += std::to_string(p.x) + "," + std::to_string(p.y) + ";";

    setStatus("Sending frame " + std::to_string(framesSent + 1) + "...");
    HttpResponse r = httpRequest(config, "POST", "/session/frame", body, REQUEST_TIMEOUT, showRequestProgress);
    if (r.error != HttpError::None || r.status != 200)
    {
        // The drawing stays on screen, so it can be sent once the problem is fixed.
        std::string text = describeFailure(r);
        if (worthRetrying(r) || r.status == 401)
            text += "\nThe drawing was kept: press A to send it again.";
        else if (isNoSession(r))
            text += " The drawing was kept: press A after Y to send it.";
        setStatus(text);
        return;
    }

    // The hub can have a session this DS did not start, for example one started
    // before the DS was restarted. Frames are added to it.
    if (sessionId.empty())
        sessionId = "current";
    framesSent++;
    clearCanvas();
    currentFramePath.clear();
    frameFullShown = false;
    drawSession();
    drawPoints();
    setStatus("Frame " + std::to_string(framesSent) + " stored. Draw the next one, or press X to finish.");
}

static void finishSession()
{
    setStatus("Making the animation. This can take up to a minute.");
    HttpResponse r = httpRequest(config, "POST", "/session/done", "", DONE_TIMEOUT, showCancellableProgress);
    if (r.error == HttpError::Cancelled)
    {
        setStatus("Stopped waiting. The hub carries on, and the iPhone app shows the animation when it is ready.");
        return;
    }
    if (r.error != HttpError::None || r.status != 200)
    {
        setStatus(describeFailure(r));
        return;
    }

    std::string label = jsonString(r.body, "ai_description");
    std::string text = "Animation ready";
    if (!label.empty())
        text += ": " + label;
    text += ". Open it in the iPhone app.";
    setStatus(text);
}

// ---------------------------------------------------------------------------

int main(void)
{
    setupTopScreen();
    showCanvas();
    drawScreen();

    std::string error;
    bool configOk = loadConfig(config, error);
    drawServer();
    std::string saveProblem = chooseHost(configOk, error);

    if (!initWifi())
        halt("The Wi-Fi hardware could not be started. Restart the console and try again.");
    connectToWifi();
    // Connecting replaced the message; a failed save must not go unnoticed.
    if (!saveProblem.empty())
        setStatus(saveProblem + "\n" + statusText);

    bool wifiShown = wifiConnected();
    int frame = 0;
    while (1)
    {
        swiWaitForVBlank();
        frame++;
        scanKeys();

        u32 kDown = keysDown();
        u32 kHeld = keysHeld();
        u32 kUp = keysUp();

        // --- DRAWING & RECORDING ---
        // Only points that are drawn are recorded, so the hub renders exactly
        // what is on the screen.
        if (kHeld & KEY_TOUCH)
        {
            touchPosition touch;
            touchRead(&touch);
            Point p = {(uint8_t)touch.px, (uint8_t)touch.py};
            if (onCanvas(touch.px, touch.py))
            {
                // Keep one place free for the pen lift that ends the frame.
                if (currentFramePath.size() < MAX_POINTS - 1)
                {
                    if (currentFramePath.empty() || currentFramePath.back().x != p.x || currentFramePath.back().y != p.y)
                    {
                        drawThickBrush(p.x, p.y);
                        currentFramePath.push_back(p);
                        drawPoints();
                    }
                    isDrawing = true;
                }
                else if (!frameFullShown)
                {
                    frameFullShown = true;
                    setStatus("This frame is full. Press A to send it.");
                }
            }
        }

        // PEN LIFT DETECTION: Insert "Break" signal (255, 255)
        if ((kUp & KEY_TOUCH) && isDrawing)
        {
            currentFramePath.push_back(PEN_LIFT);
            isDrawing = false;
            drawPoints();
        }

        // --- STATUS LIFETIME AND WI-FI STATE ---
        if (statusFrames > 0 && --statusFrames == 0)
            setStatus("");
        if (frame % SECONDS == 0 && wifiConnected() != wifiShown)
        {
            wifiShown = wifiConnected();
            drawWifi();
            if (!wifiShown)
                setStatus("Wi-Fi connection lost. Press START to reconnect.");
        }

        // --- MAPPED ACTIONS ---
        if (kDown & KEY_START)
        {
            connectToWifi();
            wifiShown = wifiConnected();
        }
        else if (kDown & KEY_SELECT)
        {
            // End the stroke in progress, so the next one is not joined to it.
            if (isDrawing)
            {
                currentFramePath.push_back(PEN_LIFT);
                isDrawing = false;
                drawPoints();
            }
            std::string host, key;
            if (typeSettings(host, key, true, false))
                useSettings(host, key);
            else
                setStatus("Nothing was changed.", NOTICE_FRAMES);
        }
        else if (kDown & KEY_Y)
        {
            startSession();
        }
        else if (kDown & KEY_A)
        {
            sendFrame();
        }
        else if (kDown & KEY_X)
        {
            finishSession();
        }
    }
    return 0;
}
