#include "config.h"
#include <fat.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <nds.h>

// Long enough for the longest DNS name (253 characters) after "SERVER_HOST=".
static const int MAX_LINE = 300;

// TWiLight Menu++ needs the explicit "fat:/" prefix; some versions need the plain path.
static const char *const ROOTS[] = {"fat:/", "/"};

// Removes trailing line endings and spaces, and leading spaces.
static char *trim(char *s)
{
    size_t len = strlen(s);
    while (len > 0 && (s[len - 1] == '\n' || s[len - 1] == '\r' || s[len - 1] == ' ' || s[len - 1] == '\t'))
        s[--len] = 0;
    while (*s == ' ' || *s == '\t')
        s++;
    return s;
}

bool isHostname(const std::string &host)
{
    if (host.empty() || host.size() > 253)
        return false;
    size_t labelStart = 0;
    for (size_t i = 0; i <= host.size(); i++)
    {
        if (i == host.size() || host[i] == '.')
        {
            size_t labelLength = i - labelStart;
            if (labelLength == 0 || labelLength > 63)
                return false;
            labelStart = i + 1;
            continue;
        }
        char c = host[i];
        bool ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-';
        if (!ok)
            return false;
    }
    return true;
}

bool isHubKey(const std::string &key)
{
    if (key.size() < 8 || key.size() > 64)
        return false;
    for (char c : key)
        if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')))
            return false;
    return true;
}

// The key of a "KEY=value" line, without surrounding spaces, or "" if the line has
// no "=". Points `value` at the value, also without surrounding spaces.
static std::string splitLine(char *line, char **value)
{
    char *equals = strchr(line, '=');
    if (!equals)
        return "";
    *equals = 0;
    *value = trim(equals + 1);
    return trim(line);
}

static bool exists(const std::string &path)
{
    struct stat st;
    return stat(path.c_str(), &st) == 0;
}

bool loadConfig(AppConfig &config, std::string &error)
{
    if (!fatInitDefault())
    {
        error = "Cannot read the SD card.";
        return false;
    }

    // TWiLight Menu++: give the SD card a few frames to settle.
    for (int i = 0; i < 30; i++)
        swiWaitForVBlank();
    config.sdReady = true;

    for (const char *root : ROOTS)
    {
        // Finish or undo a save that was interrupted (see saveConfig). If both
        // files exist, config.txt is the complete old file; if only config.tmp
        // does, it is the complete new one.
        std::string txt = std::string(root) + "config.txt";
        std::string tmp = std::string(root) + "config.tmp";
        if (exists(tmp))
        {
            if (exists(txt))
                remove(tmp.c_str());
            else
                rename(tmp.c_str(), txt.c_str());
        }
        if (exists(txt))
        {
            config.root = root;
            break;
        }
    }

    FILE *f = config.root.empty() ? NULL : fopen((config.root + "config.txt").c_str(), "r");
    if (!f)
    {
        error = "config.txt was not found in the root of the SD card.";
        return false;
    }

    // Every line is read even after a problem, so that the values that are
    // fine are kept, and saved again if the user types a new address.
    char buffer[MAX_LINE];
    bool ok = true;
    auto problem = [&](const std::string &message) {
        if (ok)
            error = message;
        ok = false;
    };
    while (fgets(buffer, sizeof(buffer), f))
    {
        size_t len = strlen(buffer);
        bool wholeLine = (len > 0 && buffer[len - 1] == '\n') || feof(f);
        if (!wholeLine)
        {
            // Skip the rest of the over-long line; refuse it if it is one we use.
            int c;
            while ((c = fgetc(f)) != EOF && c != '\n')
                ;
            char *value;
            std::string key = splitLine(buffer, &value);
            if (key == "SERVER_HOST" || key == "SERVER_PORT" || key == "SERVER_KEY")
                problem("The " + key + " line in config.txt is too long.");
            continue;
        }

        char *value;
        std::string key = splitLine(buffer, &value);
        if (key == "SERVER_HOST")
        {
            config.host = value;
            if (!isHostname(config.host))
            {
                config.host.clear();
                problem("SERVER_HOST in config.txt must be a hostname only, such as abcd-1234.ngrok-free.app.");
            }
        }
        else if (key == "SERVER_PORT")
        {
            char *end;
            long port = strtol(value, &end, 10);
            if (end == value || *end != 0 || port < 1 || port > 65535)
            {
                problem("SERVER_PORT in config.txt must be a number from 1 to 65535.");
            }
            else
            {
                config.port = (int)port;
            }
        }
        else if (key == "SERVER_KEY")
        {
            // The launcher shows the key in lowercase; accept it typed in capitals too.
            std::string hubKey = value;
            for (char &c : hubKey)
                if (c >= 'A' && c <= 'Z')
                    c = c - 'A' + 'a';
            if (isHubKey(hubKey))
                config.key = hubKey;
            else if (!hubKey.empty())
                problem("SERVER_KEY in config.txt must be the key the launcher shows: 8 to 64 letters and digits.");
        }
    }
    fclose(f);

    if (ok && config.host.empty())
        problem("config.txt has no SERVER_HOST line.");
    return ok;
}

// Reads one line of any length, without its line ending. False at the end of the file.
static bool readLine(FILE *f, std::string &line)
{
    line.clear();
    char buffer[128];
    while (fgets(buffer, sizeof(buffer), f))
    {
        line += buffer;
        if (!line.empty() && line.back() == '\n')
            break;
    }
    if (line.empty())
        return false;
    while (!line.empty() && (line.back() == '\n' || line.back() == '\r'))
        line.pop_back();
    return true;
}

static std::string keyOf(const std::string &line)
{
    size_t equals = line.find('=');
    if (equals == std::string::npos)
        return "";
    size_t start = line.find_first_not_of(" \t");
    size_t end = line.find_last_not_of(" \t", equals - 1);
    if (start == std::string::npos || start >= equals || end == std::string::npos || end < start)
        return "";
    return line.substr(start, end - start + 1);
}

bool saveConfig(AppConfig &config, std::string &error)
{
    if (!config.sdReady)
    {
        error = "The SD card could not be read, so the settings were not saved. They are used until the app is closed.";
        return false;
    }

    // Every other line of config.txt is kept as it is.
    std::vector<std::string> lines;
    if (!config.root.empty())
    {
        FILE *in = fopen((config.root + "config.txt").c_str(), "r");
        if (in)
        {
            std::string line;
            while (readLine(in, line))
                lines.push_back(line);
            fclose(in);
        }
    }

    // Write the new file next to the old one, then put it in its place. A
    // power cut at any point leaves a complete config.txt or a complete
    // config.tmp, which loadConfig turns back into config.txt.
    FILE *out = NULL;
    std::string root;
    for (const char *candidate : ROOTS)
    {
        if (!config.root.empty() && config.root != candidate)
            continue;
        out = fopen((std::string(candidate) + "config.tmp").c_str(), "w");
        if (out)
        {
            root = candidate;
            break;
        }
    }
    if (!out)
    {
        error = "The SD card could not be written, so the settings were not saved. They are used until the app is closed.";
        return false;
    }
    std::string txt = root + "config.txt";
    std::string tmp = root + "config.tmp";

    bool hostWritten = false, portWritten = false, keyWritten = false;
    std::string host = "SERVER_HOST=" + config.host;
    std::string port = "SERVER_PORT=" + std::to_string(config.port);
    std::string hubKey = "SERVER_KEY=" + config.key;
    for (const std::string &line : lines)
    {
        std::string key = keyOf(line);
        if (key == "SERVER_HOST")
        {
            if (!hostWritten)
                fprintf(out, "%s\n", host.c_str());
            hostWritten = true;
        }
        else if (key == "SERVER_PORT")
        {
            if (!portWritten)
                fprintf(out, "%s\n", port.c_str());
            portWritten = true;
        }
        else if (key == "SERVER_KEY" && !config.key.empty())
        {
            if (!keyWritten)
                fprintf(out, "%s\n", hubKey.c_str());
            keyWritten = true;
        }
        else
        {
            fprintf(out, "%s\n", line.c_str());
        }
    }
    if (!hostWritten)
        fprintf(out, "%s\n", host.c_str());
    if (!portWritten)
        fprintf(out, "%s\n", port.c_str());
    if (!keyWritten && !config.key.empty())
        fprintf(out, "%s\n", hubKey.c_str());

    bool written = fflush(out) == 0 && !ferror(out);
    fsync(fileno(out)); // fclose below also writes everything out
    written = (fclose(out) == 0) && written;
    if (!written)
    {
        remove(tmp.c_str());
        error = "Writing config.txt failed, so the settings were not saved. They are used until the app is closed.";
        return false;
    }

    remove(txt.c_str());
    if (rename(tmp.c_str(), txt.c_str()) != 0)
    {
        error = "config.txt could not be replaced. The settings are saved in config.tmp and are used from the next start.";
        return false;
    }
    config.root = root;
    return true;
}
