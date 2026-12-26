#include <sourcemod>
#include <sdkhooks>
#include <dhooks>

#pragma semicolon 1
#pragma newdecls required

// #define DEBUG_DETOURS

#define TEAM_SURVIVOR	2
#define TEAM_ZOMBIE	3

enum //explosion_t
{
	EXPLOSION_DEFAULT = 0,
	EXPLOSION_GRENADE = 1,
	EXPLOSION_MOLOTOV = 2,
	EXPLOSION_FIREWORKS = 3
};

static bool m_bPropHit;

static DynamicHook m_hIsBot;

ConVar pbc_bot_survivor_damage_prop;
ConVar pbc_bot_spitter_damage_gascan;
ConVar pbc_bot_survivor_trigger_car_alarm;
ConVar pbc_bot_survivor_startle_witch;
ConVar pbc_bot_survivor_damage_from_spit;
ConVar pbc_bot_survivor_reset_revive;

public Plugin myinfo = 
{
	name = "Player Bot Changes",
	author = "Officer Spy",
	description = "Change how the game handles certain things for bot players.",
	version = "0.0.0",
	url = ""
};

public void OnPluginStart()
{
	pbc_bot_survivor_damage_prop = CreateConVar("sm_pbc_bot_survivor_damage_prop", "1", "Let survivor bots damage props", FCVAR_NOTIFY);
	pbc_bot_spitter_damage_gascan = CreateConVar("sm_pbc_bot_spitter_damage_gascan", "1", "Let spitter bots damage gas cans", FCVAR_NOTIFY);
	pbc_bot_survivor_trigger_car_alarm = CreateConVar("sm_pbc_bot_survivor_trigger_car_alarm", "1", "Let survivor bots trigger car alarms", FCVAR_NOTIFY);
	pbc_bot_survivor_startle_witch = CreateConVar("sm_pbc_bot_survivor_startle_witch", "1", "Let survivor bots startle the wandering witch", FCVAR_NOTIFY);
	pbc_bot_survivor_damage_from_spit = CreateConVar("sm_pbc_bot_survivor_damage_from_spit", "1.0", "Multiplier for how much damage bots take from spitter acid", FCVAR_NOTIFY);
	pbc_bot_survivor_reset_revive = CreateConVar("sm_pbc_bot_survivor_reset_revive", "1", "Force bots to stop reviving players when hit by an infected", FCVAR_NOTIFY);
	
	GameData hGamedata = new GameData("l4d2.playerbotchanges");
	
	if (!hGamedata)
		ThrowError("Could not find gamedata file: l4d2.playerbotchanges!");
	
	int iFailCouint = 0;
	
	if (!RegisterHook(hGamedata, m_hIsBot, "CBasePlayer::IsBot"))
		iFailCouint++;
	
	if (iFailCouint > 0)
		ThrowError("GameData file has %d problem(s)!", iFailCouint);
	
	hGamedata.Close();
}

public void OnClientPutInServer(int client)
{
	SDKHook(client, SDKHook_OnTakeDamage, Player_OnTakeDamage);
	SDKHook(client, SDKHook_OnTakeDamageAlive, Player_OnTakeDamageAlive);
	
	if (IsNextBotPlayer(client))
		DHookEntity(m_hIsBot, true, client, _, DHookCallback_IsBot_Post);
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (!strcmp(classname, "physics_prop", false))
	{
		SDKHook(entity, SDKHook_OnTakeDamage, PropPhysics_OnTakeDamage);
		SDKHook(entity, SDKHook_OnTakeDamagePost, PropPhysics_OnTakeDamagePost);
	}
}

public Action PropPhysics_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	if (pbc_bot_survivor_damage_prop.BoolValue && IsValidSurvivorBot(attacker) && GetExplosionType(victim) != EXPLOSION_DEFAULT)
	{
		//Allows bots to damage props
		m_bPropHit = true;
	}
	
	return Plugin_Continue;
}

public void PropPhysics_OnTakeDamagePost(int victim, int attacker, int inflictor, float damage, int damagetype, int weapon, const float damageForce[3], const float damagePosition[3], int damagecustom)
{
	m_bPropHit = false;
}

public MRESReturn DHookCallback_IsBot_Post(int pThis, DHookReturn hReturn)
{
	if (m_bPropHit)
	{
		hReturn.Value = false;
		
#if defined DEBUG_DETOURS
		PrintToChatAll("[DHookCallback_IsBot_Post] return false");
#endif
		
		return MRES_Supercede;
	}
	
	return MRES_Ignored;
}

bool IsNextBotPlayer(int client)
{
	//TODO: not accurate, but not sure of any other way to tell
	return IsFakeClient(client);
}

bool IsValidSurvivorBot(int client)
{
	if (client < 1 || client > MaxClients)
		return false;
	
	if (GetClientTeam(client) != TEAM_SURVIVOR)
		return false;
	
	return IsNextBotPlayer(client);
}

int GetExplosionType(int prop)
{
	static int iOffset = -1;
	
	//m_explosionType
	//TODO: verify this is correct
	if (iOffset == -1)
		iOffset = FindDataMapInfo(prop, "m_flDefaultFadeScale") + 8;
	
	return GetEntData(prop, iOffset);
}

static bool RegisterHook(GameData gd, DynamicHook &hook, const char[] fnName)
{
	hook = DynamicHook.FromConf(gd, fnName);
	
	if (hook == null)
	{
		LogError("Failed to setup DynamicHook for \"%s\"!", fnName);
		return false;
	}
	
	return true;
}