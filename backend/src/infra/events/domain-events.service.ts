import { Injectable, Logger } from '@nestjs/common';
import { EventEmitter2 } from '@nestjs/event-emitter';
import type { DomainEventMap, DomainEventName } from './domain-events.js';

/** Typed emitter for DomainEventMap. Call it after your transaction commits. */
@Injectable()
export class DomainEvents {
  private readonly logger = new Logger(DomainEvents.name);

  constructor(private readonly emitter: EventEmitter2) {}

  /** Fires the event; listener errors are logged, never thrown back at the caller. */
  emit<K extends DomainEventName>(name: K, payload: DomainEventMap[K]): void {
    this.emitter.emitAsync(name, payload).catch((err: unknown) => {
      this.logger.error({ err, event: name }, 'Event listener failed');
    });
  }

  /** Fires the event and waits for every listener (tests, or when the caller needs the outcome). */
  async emitAndWait<K extends DomainEventName>(
    name: K,
    payload: DomainEventMap[K],
  ): Promise<void> {
    await this.emitter.emitAsync(name, payload);
  }
}
