// Minimal stand-ins for the Cytrus headers the netplay bridge additions use, so the added code can
// be compiled on the host. Signatures mirror Cytrus 6f4205a.
#pragma once

#include <algorithm>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#define ENABLE_WEB_SERVICE

using u16 = std::uint16_t;
using u32 = std::uint32_t;
using u64 = std::uint64_t;

namespace Common {
struct WebResult {
    enum class Code : u32 { Success, InvalidURL, CredentialsMissing, LibError, HttpError, WrongContent, NoWebservice };
    Code result_code;
    std::string result_string;
    std::string returned_data;
};
} // namespace Common

namespace Settings {
struct StringSetting {
    std::string value;
    const std::string& GetValue() const { return value; }
};
struct Values {
    StringSetting web_api_url;
};
inline Values values;
} // namespace Settings

namespace Network {

struct MacAddress { std::uint8_t data[6]; };
constexpr MacAddress NoPreferredMac = {0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF};

namespace VerifyUser {
struct UserData { std::string username; };
class Backend {
public:
    virtual ~Backend() = default;
    virtual UserData LoadUserData(const std::string&, const std::string&) = 0;
};
class NullBackend final : public Backend {
public:
    UserData LoadUserData(const std::string&, const std::string&) override { return {}; }
};
} // namespace VerifyUser

struct RoomInformation {
    std::string name{"Room"};
    std::string description;
    u16 port{0};
    u32 member_slots{0};
    std::string host_username;
    std::string preferred_game;
    u64 preferred_game_id{0};
};

class Room {
public:
    enum class State : std::uint8_t { Open, Closed };
    struct Member { std::string nickname; };
    using BanList = std::pair<std::vector<std::string>, std::vector<std::string>>;

    State GetState() const { return state; }
    const RoomInformation& GetRoomInformation() const { return information; }
    std::vector<Member> GetRoomMemberList() const {
        std::vector<Member> list;
        for (const auto& nickname : members)
            list.push_back(Member{nickname});
        return list;
    }
    std::vector<std::string> members;
    bool Create(const std::string& room_name, const std::string& = "", const std::string& = "",
                u16 room_port = 24872, const std::string& = "", u32 = 254, const std::string& = "",
                const std::string& = "", u64 = 0,
                std::unique_ptr<VerifyUser::Backend> = nullptr, const BanList& = {}) {
        state = State::Open;
        information.name = room_name;
        information.port = room_port;
        return true;
    }
    void Destroy() { state = State::Closed; }

private:
    State state{State::Closed};
    RoomInformation information;
};

class RoomMember {
public:
    enum class State : std::uint8_t { Uninitialized, Idle, Joining, Joined, Moderator };
    enum class Error : std::uint8_t {
        LostConnection, HostKicked, UnknownError, NameCollision, MacCollision, ConsoleIdCollision,
        WrongVersion, WrongPassword, CouldNotConnect, RoomIsFull, HostBanned, PermissionDenied,
        NoSuchUser
    };
    struct MemberInformation { std::string nickname; };
    template <typename T>
    using CallbackHandle = std::shared_ptr<std::function<void(const T&)>>;
    using MemberList = std::vector<MemberInformation>;

    State GetState() const { return state; }
    bool IsConnected() const { return state == State::Joined || state == State::Moderator; }
    RoomInformation GetRoomInformation() const { return {}; }
    const MemberList& GetMemberInformation() const { return members; }

    void Join(const std::string& nickname, const std::string&, const char* = "127.0.0.1",
              u16 = 24872, u16 = 0, const MacAddress& = NoPreferredMac, const std::string& = "",
              const std::string& = "") {
        state = State::Joined;
        members.push_back(MemberInformation{nickname});
        if (state_callback)
            (*state_callback)(state);
    }
    void Leave() { state = State::Idle; }

    CallbackHandle<State> BindOnStateChanged(std::function<void(const State&)> callback) {
        state_callback = std::make_shared<std::function<void(const State&)>>(std::move(callback));
        return state_callback;
    }
    CallbackHandle<Error> BindOnError(std::function<void(const Error&)> callback) {
        return std::make_shared<std::function<void(const Error&)>>(std::move(callback));
    }

private:
    State state{State::Idle};
    MemberList members;
    std::shared_ptr<std::function<void(const State&)>> state_callback;
    std::vector<MemberInformation> members_for_information;
};

class AnnounceMultiplayerSession {
public:
    explicit AnnounceMultiplayerSession(const std::string&) {}
    Common::WebResult Register() { return {Common::WebResult::Code::Success, "", "uid"}; }
    void Start() {}
    void Stop() {}
};

inline std::shared_ptr<Room> room;
inline std::shared_ptr<RoomMember> room_member;
inline std::weak_ptr<Room> GetRoom() { return room; }
inline std::weak_ptr<RoomMember> GetRoomMember() { return room_member; }

} // namespace Network

namespace cytrus {
enum class NETPLAY_STATE { IDLE = 0, HOSTING = 1, JOINING = 2, JOINED = 3, ERROR = 4 };

void* context;
using NetplayStateChangedCallback = void(*)(void*, int, const char*);
NetplayStateChangedCallback netplay_callback;

bool netplay_create_room(std::string name, std::string description, std::string preferred_game,
                        int port, std::string password, int max_players, std::string nickname);
void netplay_destroy_room(void);
bool netplay_join_room(std::string nickname, std::string address, int port, std::string password,
                       std::string token);
void netplay_leave_room(void);
int netplay_state(void);
std::string netplay_room_name(void);
int netplay_room_port(void);
int netplay_player_count(void);
std::string netplay_players(void);
std::string netplay_status_message(void);
void netplay_state_changed_callback(NetplayStateChangedCallback);
} // namespace cytrus
