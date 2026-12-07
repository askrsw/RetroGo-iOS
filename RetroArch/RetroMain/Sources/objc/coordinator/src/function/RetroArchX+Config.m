//
//  RetroArchX+Config.m
//  RetroGo
//
//  Created by haharsw on 2026/4/19.
//  Copyright © 2026 haharsw. All rights reserved.
//
//  ---------------------------------------------------------------------------------
//  This file is part of RetroGo.
//  ---------------------------------------------------------------------------------
//
//  RetroGo is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  RetroGo is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <https://www.gnu.org/licenses/>.
//

#import "RetroArchX+Config.h"
#import "../input/RAInputBindingProfile.h"
#import "../input/RAInputActionManager.h"
#import "../input/virtual_joypad.h"
#import "../input/RAPhoneRumble.h"
#import <AVFAudio/AVAudioSession.h>

#include <gfx/video_driver.h>
#include <gfx/video_thread_wrapper.h>
#include <gfx/video_shader_parse.h>
#include <math.h>
#include <utils/configuration.h>
#include <main/runloop.h>
#include <audio/audio_driver.h>
#include <input/input_driver.h>
#include <defines/input_defines.h>
#include <defines/video_defines.h>
#include <string.h>
#include <core/ra_core_options.h>
#include <core/ra_port_devices.h>
#include <core/core_option_manager.h>
#include <intl/msg_hash.h>
#include <utils/verbosity.h>
#include <lists/string_list.h>
#import <objc/runtime.h>
#import <Foundation+Extensions.h>
#include <utils/retrogo_log.h>

static char coreOptionConfigurationKey;

static void applyGameAudioVolume(NSInteger volume) {
    settings_t *settings = config_get_ptr();
    if (!settings) return;

    const float gain = (float)MIN(200, MAX(0, volume)) / 100.0f;
    const float decibels = gain > 0.0f ? 20.0f * log10f(gain) : -INFINITY;
    settings->floats.audio_volume = isfinite(decibels) ? decibels : -80.0f;
    audio_set_float(AUDIO_ACTION_VOLUME_GAIN, decibels);
}

@interface RAInputDevice()
@property(nonatomic, readwrite, assign) NSInteger slot;
@property(nonatomic, readwrite, copy) NSString *name;
@property(nonatomic, readwrite, assign) NSInteger port;
@property(nonatomic, readwrite, assign) uint16_t vid;
@property(nonatomic, readwrite, assign) uint16_t pid;
@property(nonatomic, readwrite, assign) BOOL autoconfigured;
@property(nonatomic, readwrite, copy) NSString *joypadDriver;
@end

@implementation RAConfig
@end

@implementation RAInputDevice
@end

@implementation RAInputCoreCapabilities
@end

@implementation RetroArchX (Config)

+ (unsigned)appRetroLanguage {
    return [[NSBundle currentSimpleLanguageKey] isEqualToString:@"zh"]
        ? RETRO_LANGUAGE_CHINESE_SIMPLIFIED : RETRO_LANGUAGE_ENGLISH;
}

- (void)applyLogLevels {
#if defined(_DEBUG)
    const unsigned level = RETRO_LOG_WARN;  // RETRO_LOG_INFO
#else
    const unsigned level = RETRO_LOG_WARN;
#endif
    verbosity_set_log_level(level);
    settings_t *settings = config_get_ptr();
    if (settings) {
        settings->uints.libretro_log_level = level;
    }
}

- (void)config:(RAConfig *)cfg {
    // Choose the session category before the audio output driver starts.
    NSError *audioSessionError = nil;
    AVAudioSessionCategory category = cfg.keepOtherAudioPlaying
        ? AVAudioSessionCategoryAmbient : AVAudioSessionCategorySoloAmbient;
    if (![[AVAudioSession sharedInstance] setCategory:category error:&audioSessionError]) {
        RETROGO_LOGE(GAME, "Failed to configure game audio session (%{public}ld)", (long)audioSessionError.code);
    }

    @synchronized (self) {
        NSDictionary *pending = cfg.coreOptions && cfg.coreOptionsCoreId
            ? @{ @"coreId": cfg.coreOptionsCoreId, @"values": [cfg.coreOptions copy] } : nil;
        objc_setAssociatedObject(self, &coreOptionConfigurationKey, pending, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [self p_enforceBuiltinTurboDisabled];
    [self p_enforceFrontendOwnsPause];
    [self p_enforceFrontendOwnsDeviceRumble];

    // Cores read the frontend language when they load (option labels, BIOS
    // language defaults); follow the App language, which may differ from the
    // system one and can change while the App runs.
    msg_hash_set_uint(MSG_HASH_USER_LANGUAGE, [RetroArchX appRetroLanguage]);

    [self applyLogLevels];

    video_driver_set_threaded(cfg.logicThread);

    [self setVirtualDevicePort:cfg.overlayTouchPlayer];

    settings_t *settings = config_get_ptr();
    if(settings != nil) {
        // RetroGo owns Shader scope; never auto-load a previous game's RA preset.
        settings->bools.video_shader_enable = false;
        settings->bools.auto_shaders_enable = false;
        runloop_state_get_ptr()->runtime_shader_preset_path[0] = '\0';
        [self p_writeCString:settings->arrays.video_driver cap:sizeof(settings->arrays.video_driver) value:cfg.videoDriver];
        settings->bools.video_force_aspect = true;
        settings->uints.video_aspect_ratio_idx = ASPECT_RATIO_CORE;
        [self p_writeCString:settings->arrays.audio_driver cap:sizeof(settings->arrays.audio_driver) value:cfg.audioDriver];
        applyGameAudioVolume(cfg.gameAudioVolume);
        [self setMuteOnFastForward:cfg.muteOnFastForward];

        // settings_t outlives the game: start every launch from the standard RetroPad,
        // and let the controller init pick the configured type for this core.
        for (unsigned port = 0; port < MAX_USERS; port++) {
            settings->uints.input_libretro_device[port] = RETRO_DEVICE_JOYPAD;
        }
    }
    ra_port_devices_set_preferred(cfg.portDevice.UTF8String);

    [[RAInputActionManager shared] applyInputBindingProfile:cfg.inputBindingProfile coreCapabilities:cfg.coreCaps useLock:YES];
}

- (void)updateVideoStretch:(BOOL)enabled landscape:(BOOL)landscape {
    NSAssert(NSThread.isMainThread, @"Video stretch updates require the render thread");
    id<RAGameLoopRunner> runner = self.gameLogicRunner;
    if (!runner) return;

    [runner suspendGameLoopAndPerformSync:^NSObject * {
        settings_t *settings = config_get_ptr();
        if (!settings || !video_state_get_ptr()->data) return nil;

        const float aspect = video_driver_get_core_aspect();
        const bool stretch = enabled && isfinite(aspect) && aspect > 0.0f &&
            (landscape ? aspect > 1.0f : aspect < 1.0f);
        const unsigned ratio = stretch ? ASPECT_RATIO_FULL : ASPECT_RATIO_CORE;
        if (settings->bools.video_force_aspect == !stretch &&
            settings->uints.video_aspect_ratio_idx == ratio) return nil;

        settings->bools.video_force_aspect = !stretch;
        settings->uints.video_aspect_ratio_idx = ratio;
        video_driver_set_aspect_ratio();
        video_driver_cached_frame();
        return nil;
    } runOnLogicThread:NO];
}

- (NSString *)shaderVideoDriver {
    NSAssert(NSThread.isMainThread, @"Shader operations require the render thread");
    if (!self.gameLogicRunner) return @"";
    video_driver_state_t *video = video_state_get_ptr();
    const video_driver_t *driver = video_driver_is_threaded()
        ? virtual_video_get_real_driver() : video->current_video;
    return driver && driver->ident ? [NSString stringWithUTF8String:driver->ident] : @"";
}

+ (void)configureShaderCacheDirectory:(NSString *)path {
    retrogo_shader_cache_set_directory(path.UTF8String);
}

+ (NSDictionary<NSString *, id> *)prepareShaderCacheSourceAtPath:(NSString *)path {
    char artifact[PATH_MAX_LENGTH];
    bool compiled = false;
    if (!retrogo_shader_cache_prepare_info(path.UTF8String, artifact, sizeof(artifact), &compiled)) return nil;
    return @{ @"path": [NSString stringWithUTF8String:artifact], @"compiled": @(compiled) };
}

- (BOOL)applyShaderAtPath:(NSString *)path values:(NSDictionary<NSString *, NSNumber *> *)values {
    NSAssert(NSThread.isMainThread, @"Shader operations require the render thread");
    id<RAGameLoopRunner> runner = self.gameLogicRunner;
    if (!runner) return NO;
    NSNumber *result = (NSNumber *)[runner suspendGameLoopAndPerformSync:^NSObject * {
        video_driver_state_t *video = video_state_get_ptr();
        if (!video || !video->data || !video->current_video || !video->current_video->set_shader)
            return @NO;
        BOOL ok = video->current_video->set_shader(video->data, RARCH_SHADER_SLANG,
                                                   path.length ? path.UTF8String : NULL);
        if (ok) {
            settings_t *settings = config_get_ptr();
            if (settings) settings->bools.video_shader_enable = path.length > 0;
            runloop_state_t *runloop = runloop_state_get_ptr();
            strlcpy(runloop->runtime_shader_preset_path, path.length ? path.UTF8String : "",
                    sizeof(runloop->runtime_shader_preset_path));
            video_shader_ctx_t context = {0};
            if (path.length && video_shader_driver_get_current_shader(&context) && context.data) {
                for (unsigned i = 0; i < context.data->num_parameters; i++) {
                    struct video_shader_parameter *p = &context.data->parameters[i];
                    NSNumber *value = values[[NSString stringWithUTF8String:p->id]];
                    if (value && isfinite(value.doubleValue))
                        p->current = fminf(p->maximum, fmaxf(p->minimum, value.floatValue));
                }
            }
            video_driver_cached_frame();
        }
        return @(ok);
    } runOnLogicThread:NO];
    return result.boolValue;
}

- (BOOL)setShaderValue:(double)value forParameter:(NSString *)parameter {
    NSAssert(NSThread.isMainThread, @"Shader operations require the render thread");
    if (!self.gameLogicRunner || !isfinite(value)) return NO;
    NSNumber *result = (NSNumber *)[self.gameLogicRunner suspendGameLoopAndPerformSync:^NSObject * {
        video_shader_ctx_t context = {0};
        if (!video_shader_driver_get_current_shader(&context) || !context.data) return @NO;
        for (unsigned i = 0; i < context.data->num_parameters; i++) {
            struct video_shader_parameter *p = &context.data->parameters[i];
            if (strcmp(p->id, parameter.UTF8String) == 0) {
                p->current = fminf(p->maximum, fmaxf(p->minimum, (float)value));
                video_driver_cached_frame();
                return @YES;
            }
        }
        return @NO;
    } runOnLogicThread:NO];
    return result.boolValue;
}

- (NSArray<NSDictionary<NSString *,id> *> *)currentShaderParameters {
    NSAssert(NSThread.isMainThread, @"Shader operations require the render thread");
    if (!self.gameLogicRunner) return @[];
    NSArray *result = (NSArray *)[self.gameLogicRunner suspendGameLoopAndPerformSync:^NSObject * {
        video_shader_ctx_t context = {0};
        if (!video_shader_driver_get_current_shader(&context) || !context.data) return @[];
        NSMutableArray *parameters = [NSMutableArray array];
        for (unsigned i = 0; i < context.data->num_parameters; i++) {
            struct video_shader_parameter *p = &context.data->parameters[i];
            [parameters addObject:@{@"id": [NSString stringWithUTF8String:p->id],
                @"title": [NSString stringWithUTF8String:p->desc], @"initial": @(p->initial),
                @"minimum": @(p->minimum), @"maximum": @(p->maximum), @"step": @(p->step),
                @"current": @(p->current)}];
        }
        return parameters;
    } runOnLogicThread:NO];
    return result ?: @[];
}

- (void)setFastForwardMultiplier:(double)multiplier {
    if (self.currentCoreItem == nil || self.gameLogicRunner == nil) {
        return;
    }

    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.gameLogicRunner setFastForwardMultiplier:multiplier];
        });
        return;
    } else {
        [self.gameLogicRunner setFastForwardMultiplier:multiplier];
    }
}

- (BOOL)prepareCoreOptionsForCoreId:(NSString *)coreId {
    NSDictionary *pending;
    @synchronized (self) {
        pending = objc_getAssociatedObject(self, &coreOptionConfigurationKey);
        objc_setAssociatedObject(self, &coreOptionConfigurationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    ra_core_options_clear();
    if (![pending[@"coreId"] isEqualToString:coreId]) return YES;
    NSDictionary<NSString *, NSString *> *values = pending[@"values"];
    NSArray<NSString *> *keys = values.allKeys;
    const char **rawKeys = keys.count ? calloc(keys.count, sizeof(char *)) : NULL;
    const char **rawValues = keys.count ? calloc(keys.count, sizeof(char *)) : NULL;
    if (keys.count && (!rawKeys || !rawValues)) {
        free(rawKeys); free(rawValues);
        return NO;
    }
    for (NSUInteger i = 0; i < keys.count; i++) {
        rawKeys[i] = keys[i].UTF8String;
        rawValues[i] = values[keys[i]].UTF8String;
    }
    BOOL result = ra_core_options_set(rawKeys, rawValues, keys.count, true);
    free(rawKeys); free(rawValues);
    RETROGO_LOGI(CORE_OPTION, "Prepared %{public}@ launch snapshot (%lu options, success=%d)", coreId, (unsigned long)keys.count, result);
    return result;
}

- (BOOL)updateRunningCoreOption:(NSString *)value forKey:(NSString *)key {
    if (self.currentCoreItem == nil || self.dummyCoreRunning) return NO;
    BOOL result = ra_core_options_queue_update(key.UTF8String, value.UTF8String);
    RETROGO_LOGI(CORE_OPTION, "Live update %{public}@=%{public}@ (queued=%d)", key, value, result);
    return result;
}

- (void)clearCoreOptionConfiguration {
    @synchronized (self) {
        objc_setAssociatedObject(self, &coreOptionConfigurationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    ra_core_options_clear();
}

- (void)setMuteOnFastForward:(BOOL)value {
    settings_t *settings = config_get_ptr();
    if (settings == nil) {
        return;
    }

    settings->bools.audio_fastforward_mute = value;
    [self p_applyFastForwardMuteState:value];
}

- (void)updateGameAudioVolume:(NSInteger)volume {
    NSAssert(NSThread.isMainThread, @"Game volume updates must be requested on the main thread");
    [self.gameLogicRunner suspendGameLoopAndPerformSync:^NSObject * {
        applyGameAudioVolume(volume);
        return nil;
    } runOnLogicThread:YES];
}

- (NSArray<NSString *> *)availableVideoDrivers {
    const char *rawOptions = config_get_video_driver_options();
    if (rawOptions == NULL || rawOptions[0] == '\0') {
        return @[];
    }

    NSString *options = @(rawOptions);
    return [self p_convertDriverStringToArray:options];
}

- (NSString *)defaultVideoDriver {
    const char *ident = config_get_default_video();
    if (ident == NULL || ident[0] == '\0') {
        return @"";
    }
    return @(ident);
}

- (NSArray<NSString *> *)availableAudioDrivers {
    const char *rawOptions = config_get_audio_driver_options();
    if (rawOptions == NULL || rawOptions[0] == '\0') {
        return @[];
    }

    NSString *options = @(rawOptions);
    return [self p_convertDriverStringToArray:options];
}

- (NSString *)defaultAudioDriver {
    const char *ident = config_get_default_audio();
    if (ident == NULL || ident[0] == '\0') {
        return @"";
    }
    return @(ident);
}

- (NSArray<RAInputDevice *> *)availableInputDevices {
    settings_t *settings = config_get_ptr();
    NSMutableArray<RAInputDevice *> *result = [NSMutableArray array];

    NSMutableDictionary<NSNumber *, NSNumber *> *deviceSlotToPlayerPort = [NSMutableDictionary dictionary];
    if (settings != nil) {
        for (unsigned playerPort = 0; playerPort < MAX_USERS; playerPort++) {
            unsigned deviceSlot = settings->uints.input_joypad_index[playerPort];
            if (deviceSlot < MAX_INPUT_DEVICES) {
                deviceSlotToPlayerPort[@(deviceSlot)] = @(playerPort);
            }
        }
    }

    for (unsigned deviceSlot = 0; deviceSlot < MAX_INPUT_DEVICES; deviceSlot++) {
        const char *displayName = input_config_get_device_display_name(deviceSlot);
        const char *name = input_config_get_device_name(deviceSlot);
        const char *resolvedName = (displayName != NULL && displayName[0] != '\0') ? displayName : name;
        if (resolvedName == NULL || resolvedName[0] == '\0') {
            continue;
        }

        NSString *deviceName = @(resolvedName);

        NSNumber *mappedPort = deviceSlotToPlayerPort[@(deviceSlot)];
        NSString *joypadDriver = @"";
        const char *rawJoypadDriver = input_config_get_device_joypad_driver(deviceSlot);
        if (rawJoypadDriver != NULL && rawJoypadDriver[0] != '\0') {
            joypadDriver = @(rawJoypadDriver);
        }

        RAInputDevice *device = [[RAInputDevice alloc] init];
        device.slot = (NSInteger)deviceSlot;
        device.name = deviceName;
        device.port = mappedPort != nil ? mappedPort.integerValue : -1;
        device.vid = input_config_get_device_vid(deviceSlot);
        device.pid = input_config_get_device_pid(deviceSlot);
        device.autoconfigured = input_config_get_device_autoconfigured(deviceSlot);
        device.joypadDriver = joypadDriver;
        [result addObject:device];
    }

    return result;
}

- (BOOL)setVirtualDevicePort:(int)port {
    if (port < 0 || port >= (int)MAX_USERS) {
        return NO;
    }
    return virtual_joypad_set_target_port((unsigned)port);
}

- (BOOL)setPhysicalDeviceSlot:(int)slot toPort:(int)port {
    settings_t *settings = config_get_ptr();
    if (settings == nil) {
        return NO;
    }
    if (port < 0 || port >= (int)MAX_USERS) {
        return NO;
    }
    if (slot < 0 || slot >= (int)MAX_INPUT_DEVICES) {
        return NO;
    }

    const char *displayName = input_config_get_device_display_name((unsigned)slot);
    const char *name = input_config_get_device_name((unsigned)slot);
    const char *resolvedName = (displayName != NULL && displayName[0] != '\0') ? displayName : name;
    if (resolvedName == NULL || resolvedName[0] == '\0') {
        return NO;
    }

    unsigned targetPort = (unsigned)port;
    unsigned targetSlot = (unsigned)slot;
    unsigned currentSlot = settings->uints.input_joypad_index[targetPort];

    if (currentSlot == targetSlot) {
        return YES;
    }

    int occupiedPort = -1;
    for (unsigned candidatePort = 0; candidatePort < MAX_USERS; candidatePort++) {
        if ((int)candidatePort == port) {
            continue;
        }
        if (settings->uints.input_joypad_index[candidatePort] == targetSlot) {
            occupiedPort = (int)candidatePort;
            break;
        }
    }

    settings->uints.input_joypad_index[targetPort] = targetSlot;
    if (occupiedPort >= 0) {
        settings->uints.input_joypad_index[(unsigned)occupiedPort] = currentSlot;
    }

    return YES;
}

#pragma mark - Utils

- (void)p_applyFastForwardMuteState:(BOOL)muteOnFastForward {
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    audio_driver_state_t *audio_st = audio_state_get_ptr();
    if (runloop_st == nil || audio_st == nil) {
        return;
    }

    if ((runloop_st->flags & RUNLOOP_FLAG_FASTMOTION) == 0) {
        return;
    }

    if (muteOnFastForward) {
        audio_st->flags |= AUDIO_FLAG_MUTED;
    } else {
        audio_st->flags &= ~AUDIO_FLAG_MUTED;
    }
}

- (void)p_writeCString:(char *)dst cap:(size_t)cap value:(NSString *)value {
    if (!dst || cap == 0) return;
    memset(dst, 0, cap);
    if (value.length == 0) return;
    const char *src = value.UTF8String;
    if (!src) return;
    strncpy(dst, src, cap - 1);
    dst[cap - 1] = '\0';
}

- (NSArray<NSString *> *)p_convertDriverStringToArray:(NSString *)options {
    NSArray<NSString *> *parts = [options componentsSeparatedByString:@"|"];
    NSMutableArray<NSString *> *result = [NSMutableArray array];

    for (NSString *item in parts) {
        NSString *trimmed = [item stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length == 0) {
            continue;
        }
        if (![result containsObject:trimmed]) {
            [result addObject:trimmed];
        }
    }

    return [result copy];
}

- (void)p_enforceBuiltinTurboDisabled {
    settings_t *settings = config_get_ptr();
    if(settings != nil) {
        // RetroGo has its own turbo path (GameOverlayActionButton per-frame output +
        // RAInputActionManager extended actions). RetroArch's built-in turbo in
        // input_driver.c overlaps and duty-cycles overlay digital output — disable it
        // every game launch so a stale settings state can never reintroduce the bug.
        settings->bools.input_turbo_enable = false;
        settings->uints.input_turbo_mode   = INPUT_TURBO_MODE_CLASSIC;
    }

    // Wipe any leftover runtime turbo state from a previous game in this app session.
    input_driver_state_t *input_st = input_state_get_ptr();
    if (input_st != NULL) {
        memset(&input_st->turbo_btns, 0, sizeof(input_st->turbo_btns));
    }
}

- (void)p_enforceFrontendOwnsPause {
    settings_t *settings = config_get_ptr();
    if(settings != nil) {
        // RetroGo pauses and resumes the game itself (GamePauseCoordinator, App
        // lifecycle). RetroArch pausing on its own when the video driver loses focus
        // (App inactive, or a frame that failed to draw) leaves the runner thinking the
        // game runs while runloop_iterate waits on the main thread for every
        // video_alive call; a blocking pause from the main thread then deadlocks. It
        // also unpauses on its own when focus comes back, behind the runner's back.
        settings->bools.pause_nonactive     = false;
        settings->bools.pause_on_disconnect = false;
    }
}

- (void)p_enforceFrontendOwnsDeviceRumble {
    settings_t *settings = config_get_ptr();
    if(settings != nil) {
        // RetroGo plays rumble on the phone itself (RAPhoneRumble), only for the player
        // on the on-screen controls. RetroArch's own device vibration in mfi_joypad
        // would rumble the phone for pad 0 as well, even with a controller in hand.
        settings->bools.enable_device_vibration = false;
    }
}

- (void)setPhoneRumbleEnabled:(BOOL)enabled {
    ra_phone_rumble_set_enabled(enabled);
}

#if DEBUG
#pragma mark - Debug core option export

static NSString *ra_debug_str(const char *s) {
    return s ? ([NSString stringWithUTF8String:s] ?: @"") : @"";
}

- (nullable NSDictionary<NSString *, id> *)debugCurrentCoreOptionsSnapshot {
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    core_option_manager_t *manager = runloop_st ? runloop_st->core_options : NULL;
    if (!manager || !manager->opts) return nil;

    NSString *language;
    switch (*msg_hash_get_uint(MSG_HASH_USER_LANGUAGE)) {
        case RETRO_LANGUAGE_ENGLISH: language = @"en"; break;
        case RETRO_LANGUAGE_CHINESE_SIMPLIFIED: language = @"zh-Hans"; break;
        default: language = @""; break;
    }

    NSMutableArray *categories = [NSMutableArray arrayWithCapacity:manager->cats_size];
    for (size_t i = 0; i < manager->cats_size; i++) {
        struct core_category *cat = &manager->cats[i];
        if (!cat->key) continue;
        [categories addObject:@{
            @"key": ra_debug_str(cat->key),
            @"desc": ra_debug_str(cat->desc),
            @"info": ra_debug_str(cat->info),
        }];
    }

    NSMutableArray *options = [NSMutableArray arrayWithCapacity:manager->size];
    for (size_t i = 0; i < manager->size; i++) {
        struct core_option *opt = &manager->opts[i];
        if (!opt->key || !opt->vals || opt->vals->size == 0) continue;
        NSMutableArray *values = [NSMutableArray arrayWithCapacity:opt->vals->size];
        NSMutableArray *labels = [NSMutableArray arrayWithCapacity:opt->vals->size];
        for (size_t k = 0; k < opt->vals->size; k++) {
            NSString *value = ra_debug_str(opt->vals->elems[k].data);
            const char *label = (opt->val_labels && k < opt->val_labels->size) ? opt->val_labels->elems[k].data : NULL;
            [values addObject:value];
            [labels addObject:(label && *label) ? ra_debug_str(label) : value];
        }
        size_t def = opt->default_index < opt->vals->size ? opt->default_index : 0;
        [options addObject:@{
            @"key": ra_debug_str(opt->key),
            @"desc": ra_debug_str(opt->desc),
            @"descCategorized": ra_debug_str(opt->desc_categorized),
            @"info": ra_debug_str(opt->info),
            @"infoCategorized": ra_debug_str(opt->info_categorized),
            @"categoryKey": ra_debug_str(opt->category_key),
            @"values": values,
            @"labels": labels,
            @"defaultValue": values[def],
            @"visible": @(opt->visible),
        }];
    }

    return @{ @"language": language, @"categories": categories, @"options": options };
}
#endif

@end
