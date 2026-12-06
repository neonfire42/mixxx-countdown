#include <pebble.h>
#include <stdio.h>
#include <string.h>

static Window *window;
static TextLayer *status_layer;
static TextLayer *deck_labels[2];
static TextLayer *deck_values[2];
static AppTimer *timeout;
static char status[32] = "Waiting for phone";
static char values[2][16] = {"--:--", "--:--"};
static uint8_t warning_mask;
static bool has_live_data;

static void render(void) {
  text_layer_set_text(status_layer, status);
  for (int i = 0; i < 2; i++) {
    bool warning = warning_mask & (1 << i);
    text_layer_set_background_color(deck_values[i], warning ? GColorWhite : GColorClear);
    text_layer_set_text_color(deck_values[i], warning ? GColorBlack : GColorWhite);
    text_layer_set_text(deck_values[i], values[i]);
  }
}

static void expired(void *context) {
  timeout = NULL;
  warning_mask = 0;
  has_live_data = false;
  snprintf(status, sizeof(status), "%s", "Phone disconnected");
  for (int i = 0; i < 2; i++) {
    snprintf(values[i], sizeof(values[i]), "%s", "--:--");
  }
  render();
}

static void received(DictionaryIterator *iterator, void *context) {
  Tuple *one = dict_find(iterator, MESSAGE_KEY_DeckOne);
  Tuple *two = dict_find(iterator, MESSAGE_KEY_DeckTwo);
  Tuple *state = dict_find(iterator, MESSAGE_KEY_Status);
  Tuple *warning = dict_find(iterator, MESSAGE_KEY_NearEnd);
  if (!one || !two || !state || !warning) return;

  snprintf(values[0], sizeof(values[0]), "%s", one->value->cstring);
  snprintf(values[1], sizeof(values[1]), "%s", two->value->cstring);
  snprintf(status, sizeof(status), "%s", state->value->cstring);

  uint8_t next_warning = warning->value->uint32;
  bool live = strcmp(status, "TIME LEFT") == 0;
  if (live && has_live_data && (next_warning & ~warning_mask)) {
    static const uint32_t durations[] = {450, 150, 650};
    vibes_enqueue_custom_pattern((VibePattern) {
      .durations = durations,
      .num_segments = ARRAY_LENGTH(durations),
    });
  }
  warning_mask = next_warning;
  has_live_data = live;
  render();
  if (timeout) app_timer_cancel(timeout);
  timeout = app_timer_register(6000, expired, NULL);
}

static void refresh(ClickRecognizerRef recognizer, void *context) {
  DictionaryIterator *outbox;
  if (app_message_outbox_begin(&outbox) == APP_MSG_OK) {
    dict_write_uint8(outbox, MESSAGE_KEY_Refresh, 1);
    app_message_outbox_send();
  }
}

static void click_config(void *context) {
  window_single_click_subscribe(BUTTON_ID_SELECT, refresh);
}

static TextLayer *label(Layer *root, GRect bounds, const char *font) {
  TextLayer *layer = text_layer_create(bounds);
  text_layer_set_background_color(layer, GColorClear);
  text_layer_set_text_color(layer, GColorWhite);
  text_layer_set_font(layer, fonts_get_system_font(font));
  text_layer_set_text_alignment(layer, GTextAlignmentCenter);
  layer_add_child(root, text_layer_get_layer(layer));
  return layer;
}

static void load(Window *app_window) {
  Layer *root = window_get_root_layer(app_window);
  GRect bounds = layer_get_bounds(root);
  int width = bounds.size.w;
  int mid = bounds.size.h / 2;
  int inset = PBL_IF_ROUND_ELSE(16, 4);
  int column = (width - 2 * inset) / 2;

  status_layer = label(root, GRect(12, mid - 53, width - 24, 24), FONT_KEY_GOTHIC_18_BOLD);
  text_layer_set_text_color(status_layer, PBL_IF_COLOR_ELSE(GColorMediumAquamarine, GColorWhite));
  for (int i = 0; i < 2; i++) {
    int x = inset + i * column;
    deck_labels[i] = label(root, GRect(x, mid - 18, column, 23), FONT_KEY_GOTHIC_18_BOLD);
    deck_values[i] = label(root, GRect(x + 1, mid + 6, column - 2, 31), FONT_KEY_GOTHIC_24_BOLD);
    text_layer_set_text(deck_labels[i], i == 0 ? "DECK 1" : "DECK 2");
  }
  render();
}

static void unload(Window *app_window) {
  for (int i = 0; i < 2; i++) {
    text_layer_destroy(deck_labels[i]);
    text_layer_destroy(deck_values[i]);
  }
  text_layer_destroy(status_layer);
}

int main(void) {
  window = window_create();
  window_set_background_color(window, GColorBlack);
  window_set_window_handlers(window, (WindowHandlers) {.load = load, .unload = unload});
  window_set_click_config_provider(window, click_config);
  window_stack_push(window, true);
  app_message_register_inbox_received(received);
  app_message_open(128, 64);
  timeout = app_timer_register(6000, expired, NULL);
  app_event_loop();
  if (timeout) app_timer_cancel(timeout);
  window_destroy(window);
}
