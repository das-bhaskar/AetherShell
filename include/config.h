#ifndef CONFIG_H
#define CONFIG_H

#include <cstdint>
#include <string>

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
};

// Reads SERVER_HOST and SERVER_PORT from config.txt on the SD card. Returns
// false, with a message for the user in `error`, if the file is missing or a
// value is unusable.
bool loadConfig(AppConfig &config, std::string &error);

#endif
