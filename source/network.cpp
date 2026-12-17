#include "network.h"
#include <nds.h>
#include <dswifi9.h>
#include <wfc.h>
#include <sys/socket.h>
#include <sys/ioctl.h>
#include <netinet/in.h>
#include <netdb.h>
#include <ctype.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

// ---------------------------------------------------------------------------
// Wi-Fi
// ---------------------------------------------------------------------------

bool initWifi()
{
    // Start the hardware without connecting. Wifi_InitDefault(WFC_CONNECT) also
    // connects, but it waits with no time limit and cannot report why it failed.
    return Wifi_InitDefault(INIT_ONLY);
}

bool wifiConnected()
{
    return wfcGetStatus() == WfcStatus_Connected;
}

WifiResult connectWifi(int timeoutFrames, WifiWaitCallback onWait)
{
    if (wifiConnected())
        return WifiResult::Connected;

    // Stop an earlier attempt that is still running, so that a new one can start.
    if (wfcGetStatus() != WfcStatus_Disconnected)
    {
        Wifi_DisconnectAP();
        for (int i = 0; i < 120 && wfcGetStatus() != WfcStatus_Disconnected; i++)
            swiWaitForVBlank();
    }

    // The same two calls Wifi_InitDefault(WFC_CONNECT) makes: load the
    // connections saved in the console's settings and try each of them.
    wfcLoadFromNvram();
    if (!wfcBeginAutoConnect())
        return WifiResult::NoSettings;

    for (int frame = 0;; frame++)
    {
        WfcStatus status = wfcGetStatus();
        if (status == WfcStatus_Connected)
            return WifiResult::Connected;
        if (status == WfcStatus_Disconnected)
            return WifiResult::Failed;
        if (frame >= timeoutFrames)
        {
            Wifi_DisconnectAP();
            return WifiResult::TimedOut;
        }

        WifiStage stage = status == WfcStatus_AcquiringIP  ? WifiStage::GettingIP
                          : status == WfcStatus_Connecting ? WifiStage::Connecting
                                                           : WifiStage::Searching;
        if (onWait && onWait(stage, frame))
        {
            Wifi_DisconnectAP();
            return WifiResult::Cancelled;
        }
        swiWaitForVBlank();
    }
}

// ---------------------------------------------------------------------------
// HTTP
// ---------------------------------------------------------------------------

// How long a request may make no progress while being sent.
static const int SEND_STALL_FRAMES = 10 * 60;
// After the whole response has arrived, how long to wait for the server to
// close the connection. Closing after the server does frees the socket at once;
// closing first keeps it in use for two minutes.
static const int CLOSE_WAIT_FRAMES = 2 * 60;
// How much of the response to keep. The hub's responses are far shorter.
static const size_t MAX_KEPT = 8192;

// Closes the socket on every return path. close() does not work for sockets
// on the DS: they must be closed with closesocket().
struct Socket
{
    int fd;
    explicit Socket(int fd) : fd(fd) {}
    ~Socket()
    {
        if (fd >= 0)
            closesocket(fd);
    }
};

static bool wouldBlock()
{
    return errno == EWOULDBLOCK || errno == EAGAIN;
}

// The value of a header, or an empty string. `headers` excludes the status line's
// terminator but includes the "\r\n" before each header.
static std::string headerValue(const std::string &headers, const char *name)
{
    size_t nameLen = strlen(name);
    size_t pos = 0;
    while ((pos = headers.find("\r\n", pos)) != std::string::npos)
    {
        pos += 2;
        if (pos + nameLen < headers.size() && strncasecmp(headers.c_str() + pos, name, nameLen) == 0 &&
            headers[pos + nameLen] == ':')
        {
            size_t start = headers.find_first_not_of(" \t", pos + nameLen + 1);
            size_t end = headers.find("\r\n", pos);
            if (start == std::string::npos || start >= end)
                return "";
            return headers.substr(start, end - start);
        }
    }
    return "";
}

// Decodes a chunked body, as far as it arrived.
static std::string unchunk(const std::string &data)
{
    std::string out;
    size_t pos = 0;
    while (pos < data.size())
    {
        size_t lineEnd = data.find("\r\n", pos);
        if (lineEnd == std::string::npos)
            break;
        unsigned long size = strtoul(data.c_str() + pos, NULL, 16);
        if (size == 0)
            break;
        pos = lineEnd + 2;
        out.append(data, pos, size);
        pos += size + 2;
    }
    return out;
}

// Whether a chunked body has arrived in full: it ends with a zero-size chunk.
static bool chunkedComplete(const std::string &data)
{
    return data.compare(0, 5, "0\r\n\r\n") == 0 || data.find("\r\n0\r\n\r\n") != std::string::npos;
}

HttpResponse httpRequest(const AppConfig &config, const char *method, const char *path,
                         const std::string &body, int responseTimeoutFrames, HttpWaitCallback onWait)
{
    HttpResponse response;
    if (!wifiConnected())
    {
        response.error = HttpError::NoWifi;
        return response;
    }

    struct hostent *server = gethostbyname(config.host.c_str());
    if (!server || !server->h_addr_list || !server->h_addr_list[0])
    {
        response.error = HttpError::Dns;
        return response;
    }

    Socket sock(socket(AF_INET, SOCK_STREAM, 0));
    if (sock.fd < 0)
    {
        response.error = HttpError::Socket;
        return response;
    }

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(config.port);
    memcpy(&addr.sin_addr, server->h_addr_list[0], server->h_length);
    if (connect(sock.fd, (struct sockaddr *)&addr, sizeof(addr)) < 0)
    {
        response.error = HttpError::Connect;
        return response;
    }

    // From here on, send and receive without blocking, so that the wait can be
    // shown on screen, timed out and, if the caller allows, cancelled.
    unsigned long nonBlocking = 1;
    ioctl(sock.fd, FIONBIO, &nonBlocking);

    std::string request = std::string(method) + " " + path + " HTTP/1.1\r\n";
    request += "Host: " + config.host;
    if (config.port != 80)
        request += ":" + std::to_string(config.port);
    request += "\r\n";
    if (!config.key.empty())
        request += "Authorization: Bearer " + config.key + "\r\n";
    if (!body.empty())
        request += "Content-Type: text/plain\r\n";
    // A POST always says how long its body is, even when it has none: some
    // proxies refuse a POST without a length.
    if (!body.empty() || strcmp(method, "POST") == 0)
        request += "Content-Length: " + std::to_string(body.size()) + "\r\n";
    request += "Connection: close\r\n\r\n";
    request += body;

    // send() may accept only part of the data (the DS sends from an 8 KB
    // buffer), so keep sending until all of it is accepted.
    int frames = 0;
    int stalled = 0;
    size_t sent = 0;
    while (sent < request.size())
    {
        int n = send(sock.fd, request.data() + sent, request.size() - sent, 0);
        if (n > 0)
        {
            sent += n;
            stalled = 0;
            continue;
        }
        if (n < 0 && !wouldBlock())
        {
            response.error = HttpError::Send;
            return response;
        }
        if (++stalled > SEND_STALL_FRAMES)
        {
            response.error = HttpError::Send;
            return response;
        }
        if (onWait && onWait(frames))
        {
            response.error = HttpError::Cancelled;
            return response;
        }
        swiWaitForVBlank();
        frames++;
    }

    // Read the response until the server closes the connection.
    std::string kept;
    size_t headerEnd = std::string::npos;
    long contentLength = -1;
    bool chunked = false;
    bool complete = false;
    bool cancelled = false;
    int waited = 0;
    int afterComplete = 0;
    char buffer[1024];
    while (true)
    {
        int n = recv(sock.fd, buffer, sizeof(buffer), 0);
        if (n > 0)
        {
            if (kept.size() < MAX_KEPT)
                kept.append(buffer, n < (int)(MAX_KEPT - kept.size()) ? n : MAX_KEPT - kept.size());

            if (headerEnd == std::string::npos)
            {
                headerEnd = kept.find("\r\n\r\n");
                if (headerEnd != std::string::npos)
                {
                    std::string headers = kept.substr(0, headerEnd);
                    std::string length = headerValue(headers, "Content-Length");
                    if (!length.empty())
                        contentLength = strtol(length.c_str(), NULL, 10);
                    std::string encoding = headerValue(headers, "Transfer-Encoding");
                    for (char &c : encoding)
                        c = tolower((unsigned char)c);
                    chunked = encoding.find("chunked") != std::string::npos;
                }
            }
            if (headerEnd != std::string::npos && !complete)
            {
                size_t bodyStart = headerEnd + 4;
                if (contentLength >= 0)
                    complete = kept.size() - bodyStart >= (size_t)contentLength;
                else if (chunked)
                    complete = chunkedComplete(kept.substr(bodyStart));
            }
            continue;
        }
        if (n == 0 || !wouldBlock())
            break; // closed by the server, or the connection failed

        if (complete)
        {
            if (++afterComplete > CLOSE_WAIT_FRAMES)
                break;
        }
        else if (++waited > responseTimeoutFrames)
        {
            break;
        }
        if (!complete && onWait && onWait(frames))
        {
            cancelled = true;
            break;
        }
        swiWaitForVBlank();
        frames++;
    }

    // The status line: "HTTP/1.1 200 OK".
    if (headerEnd == std::string::npos || kept.compare(0, 7, "HTTP/1.") != 0 || kept.size() < 12)
    {
        response.error = cancelled ? HttpError::Cancelled : HttpError::NoResponse;
        return response;
    }
    response.status = atoi(kept.c_str() + 9);
    if (response.status < 100 || response.status > 599)
    {
        response.status = 0;
        response.error = HttpError::NoResponse;
        return response;
    }
    std::string rawBody = kept.substr(headerEnd + 4);
    response.body = chunked ? unchunk(rawBody) : rawBody;
    if (contentLength >= 0 && response.body.size() > (size_t)contentLength)
        response.body.resize(contentLength);
    return response;
}
