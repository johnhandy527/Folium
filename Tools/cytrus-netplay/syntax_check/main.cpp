#include "fakes.hpp"
#include "netplay_body.inc"

#include <cstdio>
#include <string>

namespace {
std::string last_message;
int last_state{-1};

void print(const char* what) {
    std::printf("%-22s state=%d name=\"%s\" port=%d players=%d players=\"%s\" status=\"%s\"\n", what,
                cytrus::netplay_state(), cytrus::netplay_room_name().c_str(),
                cytrus::netplay_room_port(), cytrus::netplay_player_count(),
                cytrus::netplay_players().c_str(), cytrus::netplay_status_message().c_str());
}
} // namespace

int main() {
    cytrus::netplay_state_changed_callback([](void*, int value, const char* message) {
        last_state = value;
        last_message = message ? message : "";
    });

    // No game loaded: Network is not initialised
    print("no network");
    std::printf("  create=%d\n", cytrus::netplay_create_room("R", "D", "G", 24872, "", 4, "Host"));
    std::printf("  join=%d\n", cytrus::netplay_join_room("Guest", "127.0.0.1", 24872, "", ""));

    // Game loaded
    Network::room = std::make_shared<Network::Room>();
    Network::room_member = std::make_shared<Network::RoomMember>();

    std::printf("  create=%d\n", cytrus::netplay_create_room("My Room", "Desc", "MK7", 24872, "", 4, "Host"));
    print("after create");

    Network::room->members = {"Guest"};
    print("with a guest");
    std::printf("  last callback: state=%d message=\"%s\"\n", last_state, last_message.c_str());

    cytrus::netplay_destroy_room();
    print("after destroy");

    // Guest side
    Network::room.reset();
    Network::room_member->Join("Guest", "", "192.168.1.20", 24872, 0, Network::NoPreferredMac, "", "");
    std::printf("  join=%d\n", cytrus::netplay_join_room("Guest", "192.168.1.20", 24872, "", ""));
    print("after join");
    cytrus::netplay_leave_room();
    print("after leave");
    return 0;
}
