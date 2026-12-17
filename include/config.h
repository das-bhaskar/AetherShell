#ifndef CONFIG_H
#define CONFIG_H

#include <cstdint>
#include <string>
#include <vector>

// A touch point on the bottom screen. {255, 255} marks a pen lift.
struct Point
{
    uint8_t x;
    uint8_t y;
};

struct AppConfig
{
    std::string host;
    int port = 80;
    bool sdReady = false; // the SD card was opened
    std::string root;     // the folder config.txt is in: "fat:/" or "/"
};

// Reads SERVER_HOST and SERVER_PORT from config.txt on the SD card. Returns
// false, with a message for the user in `error`, if the file is missing or a
// value is unusable.
bool loadConfig(AppConfig &config, std::string &error);

// Writes config.host and config.port to config.txt, keeping its other lines.
// Returns false, with a message for the user in `error`, if it could not.
bool saveConfig(AppConfig &config, std::string &error);

// Whether `host` is a valid DNS name: letters, digits and dashes, in
// dot-separated labels of 1 to 63 characters, 253 characters in all.
bool isHostname(const std::string &host);

#endif
