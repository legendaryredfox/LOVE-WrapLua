-- Checks love.data.hash (native/src/hash.c) against digests from coreutils on the console and logs HASH ok / HASH FAIL
-- lines. The 1000-byte input crosses several 64 and 128 byte blocks; "" and "abc" hit the padding edge cases.
local long = {}
for i = 1, 1000 do long[i] = string.char((i * 37) % 256) end
long = table.concat(long)
local want = {
    { "md5", "", "d41d8cd98f00b204e9800998ecf8427e" },
    { "md5", "abc", "900150983cd24fb0d6963f7d28e17f72" },
    { "md5", long, "fdc37493f521af74ccc58640c721a7c1" },
    { "sha1", "", "da39a3ee5e6b4b0d3255bfef95601890afd80709" },
    { "sha1", "abc", "a9993e364706816aba3e25717850c26c9cd0d89d" },
    { "sha1", long, "efd8de99cb1671b03f005004843b231c68e61c19" },
    { "sha224", "", "d14a028c2a3a2bc9476102bb288234c415a2b01f828ea62ac5b3e42f" },
    { "sha224", "abc", "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7" },
    { "sha224", long, "5b90586ca9cc11a6656cb5d246e5bf924405a5455544d12b54947453" },
    { "sha256", "", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" },
    { "sha256", "abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" },
    { "sha256", long, "3fb1833c5d64369dd4ca4842202160daf44d1786d181859151096ca9cd474c89" },
    { "sha384", "", "38b060a751ac96384cd9327eb1b1e36a21fdb71114be07434c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b" },
    { "sha384", "abc", "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7" },
    { "sha384", long, "1df26fd1d08d216f1df9de59f48758945a38013b61dfd0e08279eb5b7af50f297d54af259e84631c9c3de0922b2b6834" },
    { "sha512", "", "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e" },
    { "sha512", "abc", "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f" },
    { "sha512", long, "bfda1e8f7fc91113fce1b27a35ac60ee5ea2e886bb6f8ec2e673983d87ce96930ae59fbb4ca0f56abd1724bd5f8cdca1640d07a6d9f8b54960e6cc67b662d348" },
}
local fails = 0

function love.load()
    for _, w in ipairs(want) do
        local got = love.data.encode("string", "hex", love.data.hash(w[1], w[2]))
        if got ~= w[3] then fails = fails + 1 end
        PSP_LOG("HASH " .. (got == w[3] and "ok   " or "FAIL ") .. w[1] .. " len " .. #w[2])
    end
    local rejected = not pcall(love.data.hash, "crc32", "abc")
    if not rejected then fails = fails + 1 end
    PSP_LOG("HASH " .. (rejected and "ok   " or "FAIL ") .. "unknown name raises")
    PSP_LOG("HASH done fails=" .. fails)
    love.event.quit()
end
