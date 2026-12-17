#ifndef NETWORK_H
#define NETWORK_H

#include <string>
#include "config.h"

enum class WifiStage
{
    Searching,   // looking for a saved access point
    Connecting,  // associating with it
    GettingIP,   // waiting for DHCP
};

// Called once a frame while waiting. Returns true to stop waiting.
typedef bool (*WifiWaitCallback)(WifiStage stage, int frames);
typedef bool (*HttpWaitCallback)(int frames);

// Starts the Wi-Fi hardware. Call once. Returns false if it cannot be started.
bool initWifi();

enum class WifiResult
{
    Connected,
    NoSettings,  // connecting could not start, as when no connection is saved
    Failed,      // every saved connection was tried and none worked
    TimedOut,
    Cancelled,
};

// Connects using the connections saved in the console's Wi-Fi settings. Gives
// up after `timeoutFrames`, or when `onWait` returns true.
WifiResult connectWifi(int timeoutFrames, WifiWaitCallback onWait);
bool wifiConnected();

enum class HttpError
{
    None,        // a response arrived; see status
    NoWifi,      // not connected to Wi-Fi
    Dns,         // the host name did not resolve
    Socket,      // no free socket
    Connect,     // the server did not accept the connection
    Send,        // the request could not be sent in full
    NoResponse,  // no response before the timeout
    Cancelled,   // stopped by the user
};

struct HttpResponse
{
    HttpError error = HttpError::None;
    int status = 0;    // the HTTP status code, when error is None
    std::string body;  // the start of the response body
};

// Sends one HTTP/1.1 request and reads the response. `responseTimeoutFrames`
// is how long to wait for the response after the request is sent. `onWait`,
// if given, is called every frame while sending and waiting.
HttpResponse httpRequest(const AppConfig &config, const char *method, const char *path,
                         const std::string &body, int responseTimeoutFrames, HttpWaitCallback onWait);

#endif
