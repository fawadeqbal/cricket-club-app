import { Injectable, type PipeTransform } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** A route id the caller chooses (the app makes ids on the phone): any UUID, stored lower-case. */
@Injectable()
export class IdPipe implements PipeTransform<unknown, string> {
  transform(value: unknown): string {
    if (typeof value !== 'string' || !UUID.test(value))
      throw Errors.badRequest('This id is not valid', 'INVALID_ID');
    return value.toLowerCase();
  }
}
