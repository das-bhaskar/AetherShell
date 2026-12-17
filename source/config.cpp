#include "config.h"
#include <fat.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <nds.h>

// Long enough for the longest DNS name (253 characters) after "SERVER_HOST=".
static const int MAX_LINE = 300;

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

// A hostname, such as abcd-1234.ngrok-free.app: letters, digits, dots and dashes.
static bool isHostname(const std::string &host)
{
    if (host.empty() || host.size() > 253)
        return false;
    for (char c : host)
    {
        bool ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '-';
        if (!ok)
            return false;
    }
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

    // TWiLight Menu++ needs the explicit "fat:/" prefix; some versions need the plain path.
    FILE *f = fopen("fat:/config.txt", "r");
    if (!f)
        f = fopen("/config.txt", "r");
    if (!f)
    {
        error = "config.txt was not found in the root of the SD card.";
        return false;
    }

    char buffer[MAX_LINE];
    bool ok = true;
    while (ok && fgets(buffer, sizeof(buffer), f))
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
            if (key == "SERVER_HOST" || key == "SERVER_PORT")
            {
                error = "The " + key + " line in config.txt is too long.";
                ok = false;
            }
            continue;
        }

        char *value;
        std::string key = splitLine(buffer, &value);
        if (key == "SERVER_HOST")
        {
            config.host = value;
            if (!isHostname(config.host))
            {
                error = "SERVER_HOST in config.txt must be a hostname only, such as abcd-1234.ngrok-free.app.";
                ok = false;
            }
        }
        else if (key == "SERVER_PORT")
        {
            char *end;
            long port = strtol(value, &end, 10);
            if (end == value || *end != 0 || port < 1 || port > 65535)
            {
                error = "SERVER_PORT in config.txt must be a number from 1 to 65535.";
                ok = false;
            }
            else
            {
                config.port = (int)port;
            }
        }
    }
    fclose(f);

    if (ok && config.host.empty())
    {
        error = "config.txt has no SERVER_HOST line.";
        ok = false;
    }
    return ok;
}
