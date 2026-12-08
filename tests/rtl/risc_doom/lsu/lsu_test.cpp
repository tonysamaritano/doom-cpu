#include "Vrisc_doom_lsu.h"
#include "verilated_cov.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <optional>
#include <random>
#include <string_view>
#include <unordered_map>

namespace
{
struct Operation
{
    bool store;
    unsigned code;
    uint32_t address;
    uint32_t data = 0;
    bool can_fault = false;
    bool access_fault = false;
};

struct Transaction
{
    Operation operation;
    unsigned width;
    bool illegal;
    bool misaligned;
    bool complete;
    uint32_t response = 0;
    uint32_t result = 0;
};

class LsuTest
{
  public:
    explicit LsuTest(VerilatedContext &context) : dut(&context)
    {
    }

    void run()
    {
        scenario = "reset suppresses handshakes";
        tick(Operation{true, 2, io_word}, true, true, true, true);

        scenario = "operation legality and alignment";
        for (bool store : {false, true})
            for (unsigned code = 0; code < 16; ++code)
                for (unsigned lane = 0; lane < 4; ++lane)
                    execute({store, code, 0xfffffffcu + lane, 0x72c5a63bu});

        scenario = "signed and unsigned loads at their sign boundaries";
        seed_word(io_word, 0x807f8000u);
        for (unsigned lane = 0; lane < 4; ++lane)
        {
            execute({false, 0, io_word + lane});
            execute({false, 3, io_word + lane});
        }
        seed_word(io_word, 0x80007fffu);
        for (unsigned lane : {0u, 2u})
        {
            execute({false, 1, io_word + lane});
            execute({false, 4, io_word + lane});
        }
        execute({false, 2, io_word});

        scenario = "LSU offer timing on a ready bus";
        const Operation timing_load{false, 2, io_word};
        expect(tick(timing_load, true, false, true) == TEST_UARCH_LSU_OFFER,
               "first opportunity to offer the request");
        if (!TEST_UARCH_LSU_OFFER)
            expect(tick(timing_load, true, false, true),
                   "registered request did not offer on the next cycle");
        scenario = "LSU completion timing on the response edge";
        tick({}, true, true, true);
        expect(queue.empty() == TEST_UARCH_LOAD_BYPASS,
               "response edge completion");
        drain();

        scenario = "streaming requests with one-cycle memory";
        for (unsigned lane = 0; lane < 32; ++lane)
        {
            const Operation op{lane % 2 == 0, 0, io_word + lane % 4, lane};
            accept(op, true);
        }
        drain();

        scenario = "full credits, registered return, and ordered completions";
        const Operation first{true, 0, io_word, 0x45};
        const Operation second{false, 0, io_word};
        const Operation third{false, 3, io_word + 2};
        accept(first, false, false);
        accept(second, false, false);
        expect(!tick(third, true, false, false), "offer exceeded capacity");
        expect(!tick(third, true, true, false), "response reopened credit");
        expect(!tick(third, true, true, true),
               "pop reopened credit on its edge");
        accept(third, false, false);
        drain();

        scenario = "access fault after an older load serializes younger stores";
        const Operation failing{false, 1, io_word + 2, 0, true, true};
        accept(second, false, true);
        accept(failing, false, true);
        expect(!tick(first, true, true, true),
               "faultable access did not serialize");
        expect(!tick(first, true, true, false),
               "buffered fault did not serialize");
        expect(!tick(first, true, false, true),
               "serialization released on pop edge");
        accept(first, false);
        drain();

        scenario = "reset cancels offers, queued replies and buffered results";
        seed_word(io_word, 0xa0785634u);
        expect(!tick(first, false, false, false),
               "stalled bus accepted a store");
        tick(first, true, false, true, true);
        expect_word(io_word, 0xa0785634u);
        if (!TEST_UARCH_LSU_OFFER)
        {
            expect(!tick(first, false, false, false),
                   "unregistered offer transferred");
            tick({}, true, false, false);
            expect_word(io_word, 0xa0785634u);
        }
        accept(first, false, false);
        accept(second, false, false);
        tick({}, true, true, false);
        tick({}, true, true, true, true);
        expect_word(io_word, 0xa0785645u);
        execute(second);
        const Operation misaligned{true, 2, io_word + 1};
        expect(tick(misaligned, false, false, false),
               "local fault needed bus ready");
        tick({}, false, false, false);
        tick({}, true, false, true, true);
        execute({false, 4, io_word});

        scenario =
            "seeded overlapping requests, faults, and independent stalls";
        std::mt19937 generator(0xa71f0e5u);
        std::optional<Operation> issue;
        for (unsigned accepted = 0; accepted < 1536;)
        {
            if (!issue)
            {
                const bool write = (generator() & 1u) != 0;
                const unsigned operation = static_cast<unsigned>(
                    generator() % ((accepted & 7u) ? (write ? 3u : 5u) : 16u));
                const bool can_fault = generator() % 9 == 0;
                const uint32_t region = generator() % 4 == 0 ? 0u : io_word;
                const uint32_t address = region + generator() % 16u;
                const uint32_t data = generator();
                issue = Operation{write,     operation,
                                  address,   data,
                                  can_fault, can_fault && generator() % 3 == 0};
            }
            const bool request_ready = generator() % 5 != 0;
            const bool respond = pending_response() && generator() % 4 != 0;
            const bool consumer_ready = generator() % 3 != 0;
            if (tick(issue, request_ready, respond, consumer_ready))
            {
                ++accepted;
                issue.reset();
            }
            expect(cycle < 10000, "random transaction dispatch stalled");
        }
        drain();
        dut.final();
    }

  private:
    static constexpr unsigned capacity = 2;
    static constexpr uint32_t io_word = 0x40000000u;

    void expect(bool condition, std::string_view message) const
    {
        if (!condition)
        {
            std::cerr << scenario << ", cycle " << cycle << ": " << message
                      << '\n';
            std::exit(1);
        }
    }

    void expect_value(uint32_t actual, uint32_t expected,
                      std::string_view name) const
    {
        if (actual != expected)
        {
            std::cerr << scenario << ", cycle " << cycle << ": " << name
                      << " expected 0x" << std::hex << expected << ", got 0x"
                      << actual << '\n';
            std::exit(1);
        }
    }

    uint8_t read_byte(uint32_t address) const
    {
        const auto byte = bytes.find(address);
        if (byte != bytes.end())
            return byte->second;
        const uint32_t mixed = (address ^ (address >> 16)) * 0x045d9f3bu;
        return static_cast<uint8_t>(mixed >> 16);
    }

    void seed_word(uint32_t address, uint32_t word)
    {
        for (unsigned lane = 0; lane < 4; ++lane)
            bytes[address + lane] = static_cast<uint8_t>(word >> (8u * lane));
    }

    void expect_word(uint32_t address, uint32_t word) const
    {
        for (unsigned lane = 0; lane < 4; ++lane)
            expect_value(read_byte(address + lane), (word >> (8u * lane)) & 255,
                         "memory byte");
    }

    Transaction predict(Operation op) const
    {
        constexpr std::array<unsigned, 5> widths{1, 2, 4, 1, 2};
        const bool illegal = op.code >= (op.store ? 3u : 5u);
        const unsigned width = illegal ? 0u : widths[op.code];
        const bool misaligned = !illegal && op.address % width != 0;
        return {op, width, illegal, misaligned, illegal || misaligned};
    }

    void check_bus(const Transaction &tx) const
    {
        const auto &op = tx.operation;
        const unsigned lane = op.address % 4u;
        const unsigned mask = ((1u << tx.width) - 1) << lane;
        expect_value(dut.req_addr, op.address & ~3u, "bus aligned address");
        expect_value(dut.req_write, op.store, "bus direction");
        expect_value(dut.req_mask, mask, "bus byte mask");
        if (op.store)
            for (unsigned offset = 0; offset < tx.width; ++offset)
                expect_value((dut.req_data >> (8 * (lane + offset))) & 255,
                             (op.data >> (8 * offset)) & 255, "store byte");
    }

    void accept_bus(Transaction &tx)
    {
        const auto &op = tx.operation;
        tx.response = op.store ? 0xdeadbeefu : noise();
        if (op.access_fault)
            return;

        for (unsigned offset = 0; offset < tx.width; ++offset)
        {
            const uint32_t address = op.address + offset;
            const unsigned shift = 8 * (address % 4u);
            if (op.store)
                bytes[address] = static_cast<uint8_t>(dut.req_data >> shift);
            else
            {
                const uint32_t byte = read_byte(address);
                tx.result |= byte << (8u * offset);
                tx.response =
                    (tx.response & ~(255u << shift)) | (byte << shift);
            }
        }
        if (!op.store && op.code < 2)
        {
            const uint32_t sign = 1u << (8 * tx.width - 1);
            tx.result = (tx.result ^ sign) - sign;
        }
    }

    Transaction *pending_response()
    {
        for (auto &entry : queue)
            if (!entry.complete)
                return &entry;
        return nullptr;
    }

    // Evaluate against the pre-edge queue, then apply simultaneous transfers.
    // In particular the response cannot admit an offer on a full queue.
    bool tick(std::optional<Operation> issue, bool request_ready, bool respond,
              bool consumer_ready, bool reset = false)
    {
        const auto op = issue.value_or(Operation{
            (noise() & 1u) != 0, static_cast<unsigned>(noise() & 15u),
            static_cast<uint32_t>(noise()), static_cast<uint32_t>(noise())});
        const Transaction incoming = predict(op);
        auto *reply = respond ? pending_response() : nullptr;
        expect(!respond || reply || reset,
               "test supplied an unsolicited response");

        dut.clk = 0;
        dut.reset = reset;
        dut.issue_valid = issue.has_value();
        dut.issue_store = op.store;
        dut.issue_operation = op.code;
        dut.issue_addr = op.address;
        dut.issue_data = op.data;
        dut.issue_can_fault = op.can_fault;
        dut.req_ready = request_ready;
        dut.rsp_valid = respond;
        dut.rsp_data = reply ? reply->response : noise();
        dut.rsp_fault = reply && reply->operation.access_fault;
        dut.out_ready = consumer_ready;
        dut.eval();

        bool accepted = false;
        if (reset)
        {
            expect(!dut.issue_ready && !dut.req_valid && !dut.out_valid,
                   "reset left a handshake enabled");
            queue.clear();
            staged = false;
        }
        else
        {
            const bool serialized =
                std::any_of(queue.begin(), queue.end(),
                            [](const Transaction &tx)
                            {
                                return tx.operation.can_fault || tx.illegal ||
                                       tx.misaligned;
                            });
            const bool eligible = !serialized && queue.size() < capacity &&
                                  (!incoming.complete || queue.empty());
            const bool candidate = issue && eligible && !incoming.complete;
            const bool offer_ready = TEST_UARCH_LSU_OFFER || staged;
            expect_value(dut.req_valid, candidate && offer_ready,
                         "bus request valid on the selected offer edge");
            if (dut.req_valid)
                check_bus(incoming);
            if (issue)
                expect_value(dut.issue_ready,
                             eligible && (incoming.complete ||
                                          (offer_ready && request_ready)),
                             "issue ready");

            if (reply && TEST_UARCH_LOAD_BYPASS)
                reply->complete = true;
            expect_value(dut.out_valid,
                         !queue.empty() && queue.front().complete,
                         "completion valid");
            if (dut.out_valid)
            {
                const auto &head = queue.front();
                expect_value(dut.out_addr, head.operation.address,
                             "completion address");
                expect_value(dut.out_data, head.result, "completion value");
                expect_value(dut.out_illegal, head.illegal,
                             "illegal operation");
                expect_value(dut.out_misaligned, head.misaligned,
                             "misalignment");
                expect_value(dut.out_access_fault,
                             !head.illegal && !head.misaligned &&
                                 head.operation.access_fault,
                             "access fault");
                if (consumer_ready)
                    queue.pop_front();
            }

            if (reply && !TEST_UARCH_LOAD_BYPASS)
                reply->complete = true;
            staged = candidate && !(staged && request_ready);

            accepted = issue && dut.issue_ready;
            if (accepted)
            {
                queue.push_back(incoming);
                if (!incoming.complete)
                    accept_bus(queue.back());
            }
        }

        dut.clk = 1;
        dut.eval();
        ++cycle;
        return accepted;
    }

    void drain()
    {
        for (unsigned step = 0; step <= capacity && !queue.empty(); ++step)
            tick({}, true, pending_response() != nullptr, true);
        expect(queue.empty(), "completion queue did not drain");
    }

    void accept(Operation op, bool respond, bool consumer_ready = true)
    {
        for (unsigned edge = 0; edge <= capacity + 1; ++edge)
            if (tick(op, true, respond && pending_response(), consumer_ready))
                return;
        expect(false, "operation was not accepted");
    }

    void execute(Operation op)
    {
        expect(queue.empty(), "directed operation did not start empty");
        accept(op, false);
        drain();
    }

    Vrisc_doom_lsu dut;
    std::mt19937 noise{0x12345678u};
    std::unordered_map<uint32_t, uint8_t> bytes;
    std::deque<Transaction> queue;
    bool staged = false;
    unsigned cycle = 0;
    std::string_view scenario;
};
} // namespace

int main(int argc, char **argv)
{
    if (argc != 2)
        return 2;
    VerilatedContext context;
    context.threads(1);
    LsuTest test(context);
    test.run();
    context.coveragep()->write(argv[1]);
}
