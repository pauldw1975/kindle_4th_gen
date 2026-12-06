local ffi = require("ffi")
local http = require("socket.http")
local socket = require("socket")
local ssl = require("ssl")

local timeout = 10

ffi.cdef[[
    typedef struct bio_st BIO;
    typedef struct x509_st X509;
    BIO *BIO_new_mem_buf(const void *buffer, int length);
    int BIO_free(BIO *bio);
    X509 *PEM_read_bio_X509(BIO *bio, X509 **certificate, void *callback, void *userdata);
    int X509_check_host(X509 *certificate, const char *hostname, size_t length, unsigned int flags, char **peername);
    void X509_free(X509 *certificate);
]]
local crypto = ffi.load("./libs/libcrypto.so.57")

local function matches_hostname(connection, host)
    local peer = connection:getpeercertificate()
    if not peer then return false end
    local pem = peer:pem()
    if not pem then return false end
    local bio = crypto.BIO_new_mem_buf(pem, #pem)
    if bio == nil then return false end
    local certificate = crypto.PEM_read_bio_X509(bio, nil, nil, nil)
    crypto.BIO_free(bio)
    if certificate == nil then return false end
    local match = crypto.X509_check_host(certificate, host, #host, 4, nil)
    crypto.X509_free(certificate)
    return match == 1
end

local function verified_socket(expected_host, ca_file)
    local connection = { transport = assert(socket.tcp()) }

    function connection:settimeout()
        return self.transport:settimeout(timeout)
    end

    function connection:connect(host, port)
        if host ~= expected_host or tonumber(port) ~= 443 then
            return nil, "Unexpected HTTPS endpoint"
        end
        local connected, err = self.transport:connect(host, port)
        if not connected then self.transport:close(); return nil, err end
        local secured
        secured, err = ssl.wrap(self.transport, {
            mode = "client",
            protocol = "any",
            options = {"no_sslv2", "no_sslv3", "no_tlsv1", "no_tlsv1_1"},
            verify = "peer",
            cafile = ca_file,
        })
        if not secured then self.transport:close(); return nil, err end
        self.transport = secured
        secured:sni(host)
        secured:settimeout(timeout)
        local verified
        verified, err = secured:dohandshake()
        if not verified then secured:close(); return nil, err end
        if not matches_hostname(secured, host) then
            secured:close()
            return nil, "HTTPS certificate hostname mismatch"
        end
        return 1
    end

    return setmetatable(connection, {
        __index = function(self, name)
            return function(_, ...) return self.transport[name](self.transport, ...) end
        end,
    })
end

local function get(host, path, user_agent, ca_file)
    local chunks, length = {}, 0
    local ok, status = http.request{
        url = "https://" .. host .. ":443" .. path,
        redirect = false,
        create = function() return verified_socket(host, ca_file) end,
        headers = { accept = "application/json", ["user-agent"] = user_agent },
        sink = function(chunk, err)
            if err then return nil, err end
            if chunk then
                length = length + #chunk
                if length > 131072 then return nil, "HTTPS response exceeded size limit" end
                chunks[#chunks + 1] = chunk
            end
            return 1
        end,
    }
    if not ok or status ~= 200 then return nil, status end
    return table.concat(chunks), status
end

return { get = get }
