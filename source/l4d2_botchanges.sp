#include <sourcemod>
#include <sdkhooks>
#include <dhooks>

#pragma semicolon 1
#pragma newdecls required

// #define DEBUG_DETOURS

#define DAMAGE_EVENTS_ONLY	1

#define TEAM_SURVIVOR	2
#define TEAM_ZOMBIE	3

#define DMG_SPITTER_ACID	DMG_ENERGYBEAM

#define INFECTED_FLAG_WITCH_WANDERING		0x00000200

enum //explosion_t
{
	EXPLOSION_DEFAULT = 0,
	EXPLOSION_GRENADE = 1,
	EXPLOSION_MOLOTOV = 2,
	EXPLOSION_FIREWORKS = 3
};

static int m_iPlayerSpatOn = -1;
static int m_iPlayerReviving = -1;
static bool m_bPropHit;
static bool m_bGasCanHit;
static bool m_bCarHit;
static bool m_bCarTouched;
static bool m_bWitchHit;

static DynamicHook m_hIsBot;

ConVar pbc_bot_survivor_damage_prop;
ConVar pbc_bot_survivor_damage_gascan;
ConVar pbc_bot_spitter_damage_gascan;
ConVar pbc_bot_survivor_trigger_car_alarm;
ConVar pbc_bot_survivor_startle_witch;
ConVar pbc_bot_survivor_normal_spit_damage;
ConVar pbc_bot_survivor_reset_revive;

#if defined EXTRA_HOOKS
static DynamicHook m_hTrySwing;

static bool m_bShoving;

ConVar pbc_bot_survivor_melee_fatigue;
#endif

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
	pbc_bot_survivor_damage_prop = CreateConVar("sm_pbc_bot_survivor_damage_prop", "1", "Let survivor bots damage explosive props", FCVAR_NOTIFY);
	pbc_bot_survivor_damage_gascan = CreateConVar("sm_pbc_bot_survivor_damage_gascan", "1", "Let survivor bots damage gas cans", FCVAR_NOTIFY);
	pbc_bot_spitter_damage_gascan = CreateConVar("sm_pbc_bot_spitter_damage_gascan", "1", "Let spitter bots damage gas cans", FCVAR_NOTIFY);
	pbc_bot_survivor_trigger_car_alarm = CreateConVar("sm_pbc_bot_survivor_trigger_car_alarm", "1", "Let survivor bots trigger car alarms", FCVAR_NOTIFY);
	pbc_bot_survivor_startle_witch = CreateConVar("sm_pbc_bot_survivor_startle_witch", "1", "Let survivor bots startle the wandering witch", FCVAR_NOTIFY);
	pbc_bot_survivor_normal_spit_damage = CreateConVar("sm_pbc_bot_survivor_normal_spit_damage", "1", "Normalize the damage from spit bots take", FCVAR_NOTIFY);
	pbc_bot_survivor_reset_revive = CreateConVar("sm_pbc_bot_survivor_reset_revive", "1", "Force bots to stop reviving players when hit by an infected", FCVAR_NOTIFY);
	
#if defined EXTRA_HOOKS
	pbc_bot_survivor_melee_fatigue = CreateConVar("sm_pbc_bot_survivor_melee_fatigue", "1", "Bots suffer from melee fatigue", FCVAR_NOTIFY);
#endif
	
	GameData hGamedata = new GameData("l4d2.playerbotchanges");
	
	if (!hGamedata)
		ThrowError("Could not find gamedata file: l4d2.playerbotchanges!");
	
	int iFailCount = 0;
	
	if (!RegisterHook(hGamedata, m_hIsBot, "CBasePlayer::IsBot"))
	{
		iFailCount++;
		LogError("Failed to setup hook for CBasePlayer::IsBot!");
	}
	
#if defined EXTRA_HOOKS
	if (!RegisterHook(hGamedata, m_hTrySwing, "CTerrorWeapon::TrySwing"))
	{
		iFailCount++;
		LogError("Failed to setup hook for CTerrorWeapon::TrySwing!");
	}
#endif
	
	hGamedata.Close();
	
	if (iFailCount > 0)
		ThrowError("GameData file has %d problem(s)!", iFailCount);
}

public void OnMapStart()
{
	m_iPlayerSpatOn = -1;
	m_iPlayerReviving = -1;
	m_bPropHit = false;
	m_bGasCanHit = false;
	m_bCarHit = false;
	m_bCarTouched = false;
	m_bWitchHit = false;
	
#if defined EXTRA_HOOKS
	m_bShoving = false;
#endif
}

public void OnClientPutInServer(int client)
{
	SDKHook(client, SDKHook_OnTakeDamageAlive, Player_OnTakeDamageAlive);
	SDKHook(client, SDKHook_OnTakeDamageAlivePost, Player_OnTakeDamageAlivePost);
	
	if (IsNextBotPlayer(client))
		DHookEntity(m_hIsBot, true, client, _, DHookCallback_IsBot_Post);
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (!strcmp(classname, "physics_prop"))
	{
		SDKHook(entity, SDKHook_OnTakeDamage, PropPhysics_OnTakeDamage);
		SDKHook(entity, SDKHook_OnTakeDamagePost, PropPhysics_OnTakeDamagePost);
	}
	else if (!strcmp(classname, "weapon_gascan"))
	{
		SDKHook(entity, SDKHook_OnTakeDamage, GasCan_OnTakeDamage);
		SDKHook(entity, SDKHook_OnTakeDamagePost, GasCan_OnTakeDamagePost);
	}
	else if (!strcmp(classname, "prop_car_alarm"))
	{
		SDKHook(entity, SDKHook_OnTakeDamage, CarProp_OnTakeDamage);
		SDKHook(entity, SDKHook_OnTakeDamagePost, CarProp_OnTakeDamagePost);
		SDKHook(entity, SDKHook_Touch, CarProp_Touch);
		SDKHook(entity, SDKHook_TouchPost, CarProp_TouchPost);
	}
	else if (!strcmp(classname, "prop_car_glass"))
	{
		//Same logic as prop_car_alarm
		SDKHook(entity, SDKHook_OnTakeDamage, CarProp_OnTakeDamage);
		SDKHook(entity, SDKHook_OnTakeDamagePost, CarProp_OnTakeDamagePost);
	}
	else if (!strcmp(classname, "witch"))
	{
		SDKHook(entity, SDKHook_OnTakeDamage, Witch_OnTakeDamage);
		SDKHook(entity, SDKHook_OnTakeDamagePost, Witch_OnTakeDamagePost);
	}
}

public Action Player_OnTakeDamageAlive(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	if (pbc_bot_survivor_normal_spit_damage.BoolValue && damagetype & DMG_SPITTER_ACID)
	{
		if (IsValidSurvivorBot(victim) /* && m_iPlayerSpatOn == -1 */)
		{
			//Don't do bot damage scaling for bots
			m_iPlayerSpatOn = victim;
		}
	}
	
	if (pbc_bot_survivor_reset_revive.BoolValue)
	{
		if (IsIncapacitated(victim) && GetClientTeam(victim) == TEAM_SURVIVOR && IsBeingRevived(victim) && !IsHangingFromLedge(victim))
		{
			int revivingPlayer = GetEntPropEnt(victim, Prop_Send, "m_reviveOwner");
			
			if (revivingPlayer != -1 && IsNextBotPlayer(revivingPlayer))
			{
				//Stop being revived from bots
				//NOTE: this has to work differently from other detours, cause CTerrorPlayer::StopBeingRevived clears the reviving player
				//so we need to remember who was doing the revive here and then clear it later
				m_iPlayerReviving = revivingPlayer;
			}
		}
	}
}

public void Player_OnTakeDamageAlivePost(int victim, int attacker, int inflictor, float damage, int damagetype, int weapon, const float damageForce[3], const float damagePosition[3], int damagecustom)
{
	if (m_iPlayerSpatOn > 0)
	{
		//So, this might look a bit strange, but in addition to reverting our variable, we are also applying a bit of fake damage here
		//to tell the actual "nextbot" of the bot that they entered spit and can handle their nextbot behavior appropriately
		m_iPlayerSpatOn = 0;
		
		//Don't actually hurt me, we just need to damage ourselves so the CBaseCombatCharacter::OnTakeDamage_Alive check passes through to reach CTerrorPlayer::OnHurtBySpit
		int iOldTakeDamage = GetEntProp(victim, Prop_Data, "m_takedamage");
		SetEntProp(victim, Prop_Data, "m_takedamage", DAMAGE_EVENTS_ONLY);
		SDKHooks_TakeDamage(victim, -1, -1, 0.0, DMG_SPITTER_ACID, _, _, _, true); //We are bypassing the hooks here to avoid a recursion
		SetEntProp(victim, Prop_Data, "m_takedamage", iOldTakeDamage);
		
		//Clear who is being spat on
		m_iPlayerSpatOn = -1;
	}
	
	if (m_iPlayerReviving != -1)
	{
		//Clear the reviving player
		m_iPlayerReviving = -1;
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

public Action GasCan_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	if (pbc_bot_survivor_damage_gascan.BoolValue && IsValidSurvivorBot(attacker))
	{
		//Allows bots to damage gas cans
		m_bGasCanHit = true;
	}
	
	if (pbc_bot_spitter_damage_gascan.BoolValue && damagetype & DMG_SPITTER_ACID && IsValidZombiePlayerBot(attacker))
	{
		if (GetEntProp(victim, Prop_Data, "m_bVulnerableToSpit"))
		{
			//Let spitter bots damage Scavenge gas cans
			m_bGasCanHit = true;
		}
	}
	
	return Plugin_Continue;
}

public void GasCan_OnTakeDamagePost(int victim, int attacker, int inflictor, float damage, int damagetype, int weapon, const float damageForce[3], const float damagePosition[3], int damagecustom)
{
	m_bGasCanHit = false;
}

public Action CarProp_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	if (pbc_bot_survivor_trigger_car_alarm.BoolValue && !GetEntProp(victim, Prop_Data, "m_bDisabled"))
	{
		if (IsValidSurvivorBot(attacker))
		{
			//Bots will trigger car alarms
			m_bCarHit = true;
		}
	}
	
	return Plugin_Continue;
}

public void CarProp_OnTakeDamagePost(int victim, int attacker, int inflictor, float damage, int damagetype, int weapon, const float damageForce[3], const float damagePosition[3], int damagecustom)
{
	m_bCarHit = false;
}

public Action CarProp_Touch(int entity, int other)
{
	if (bot_survivor_trigger_car_alarm.BoolValue && !GetEntProp(entity, Prop_Data, "m_bDisabled"))
	{
		if (IsValidSurvivorBot(other))
		{
			//NOTE: car alarms are only triggered this way if the player is dominated by a special infected. it also only works in versus modes
			m_bCarTouched = true;
		}
	}
	
	return Plugin_Continue;
}

public void CarProp_TouchPost(int entity, int other)
{
	m_bCarTouched = false;
}

public Action Witch_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	if (pbc_bot_survivor_startle_witch.BoolValue && GetInfectedFlags(victim) & INFECTED_FLAG_WITCH_WANDERING && GetEntPropFloat(victim, Prop_Send, "m_wanderrage") < 1.0)
	{
		//NOTE: m_rage shouldn't be necessary here, but there is a scenario where throwing a vomit jar on her will instantly enrage her
		//In this case, it would bypass the wander rage and the infected flags being reset, which would normally happen only when she does her delayed scream
		if (IsValidSurvivorBot(attacker) && GetEntPropFloat(victim, Prop_Send, "m_rage") < 1.0)
		{
			//Let bots piss of the wandering witch!
			m_bWitchHit = true;
		}
	}
	
	return Plugin_Continue;
}

public void Witch_OnTakeDamagePost(int victim, int attacker, int inflictor, float damage, int damagetype, int weapon, const float damageForce[3], const float damagePosition[3], int damagecustom)
{
	m_bWitchHit = false;
}

public MRESReturn DHookCallback_IsBot_Post(int pThis, DHookReturn hReturn)
{
#if defined EXTRA_HOOKS
	if (m_iPlayerSpatOn > 0 || m_iPlayerReviving == pThis || m_bPropHit || m_bGasCanHit || m_bCarHit || m_bCarTouched || m_bWitchHit || m_bShoving)
#else
	if (m_iPlayerSpatOn > 0 || m_iPlayerReviving == pThis || m_bPropHit || m_bGasCanHit || m_bCarHit || m_bCarTouched || m_bWitchHit)
#endif
	{
		hReturn.Value = false;
		
#if defined DEBUG_DETOURS
		PrintToChatAll("[DHookCallback_IsBot_Post] return false");
#endif
		
		return MRES_Supercede;
	}
	
	return MRES_Ignored;
}

#if defined EXTRA_HOOKS
public MRESReturn DHookCallback_TrySwing_Pre(int pThis, DHookParam hParams)
{
	if (IsNextBotPlayer(pThis))
	{
		//No shove penalty!
		m_bShoving = true;
	}
	
	return MRES_Ignored;
}

public MRESReturn DHookCallback_TrySwing_Post(int pThis, DHookParam hParams)
{
	m_bShoving = false;
	return MRES_Ignored;
}
#endif

bool IsIncapacitated(int client)
{
	return IsPlayerAlive(client) && GetEntProp(client, Prop_Send, "m_isIncapacitated");
}

bool IsBeingRevived(int client)
{
	return GetEntPropEnt(client, Prop_Send, "m_reviveOwner") == -1 ? false : true;
}

bool IsHangingFromLedge(int client)
{
	return GetEntProp(client, Prop_Send, "m_isHangingFromLedge");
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

bool IsValidZombiePlayerBot(int client)
{
	if (client < 1 || client > MaxClients)
		return false;
	
	if (GetClientTeam(client) != TEAM_ZOMBIE)
		return false;
	
	return IsNextBotPlayer(client);
}

int GetInfectedFlags(int infected)
{
	static int iOffset = -1;
	
	//m_nInfectedFlags
	//TODO: verify this is correct
	if (iOffset == -1)
		iOffset = GetEntSendPropOffs(infected, "m_nFallenFlags", true) - 4;
	
	return GetEntData(infected, iOffset);
}

static bool RegisterHook(GameData gd, DynamicHook &hook, const char[] fnName)
{
	hook = DynamicHook.FromConf(gd, fnName);
	
	if (!hook)
	{
		LogError("Failed to setup DynamicHook for \"%s\"!", fnName);
		return false;
	}
	
	return true;
}
