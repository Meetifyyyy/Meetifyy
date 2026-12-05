/// Campus Events board, detail screen, and create/edit form (P9).
library;

export 'application/event_detail_controller.dart'
    show campusEventDetailProvider, findCachedCampusEvent;
export 'application/events_controller.dart'
    show
        CampusEventScopeController,
        CampusEventScopeState,
        campusEventsProvider,
        removeEventAcrossScopes,
        syncEventAcrossScopes;
export 'domain/event_date_time.dart';
export 'screens/campus_event_detail_screen.dart' show CampusEventDetailScreen;
export 'screens/campus_events_screen.dart' show CampusEventsScreen;
export 'sheets/event_form_sheet.dart' show showCampusEventFormSheet;
export 'widgets/campus_empty_state.dart' show CampusEmptyState;
export 'widgets/event_card.dart' show CampusEventCard;
export 'widgets/event_section.dart' show CampusEventSection;
export 'widgets/event_facts.dart' show CampusEventFacts;
