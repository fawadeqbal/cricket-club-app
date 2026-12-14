import { type ArgumentsHost, Catch } from '@nestjs/common';
import { AppException } from '../../common/errors/app.exception.js';
import { AllExceptionsFilter } from '../../common/filters/all-exceptions.filter.js';

/**
 * Keeps the sentence the app showed when the legacy function refused a role
 * ("Only the club owner or an admin can start the trial."), for the guard's
 * NOT_A_MEMBER / ROLE_NOT_ALLOWED answers on one route. Codes stay the same.
 *
 *   @UseFilters(new RoleRefusal('Only the club owner, an admin or the treasurer can pay for Pro.'))
 */
@Catch()
export class RoleRefusal extends AllExceptionsFilter {
  constructor(private readonly message: string) {
    super();
  }

  override catch(exception: unknown, host: ArgumentsHost): void {
    if (
      exception instanceof AppException &&
      (exception.code === 'NOT_A_MEMBER' ||
        exception.code === 'ROLE_NOT_ALLOWED')
    ) {
      super.catch(
        new AppException(exception.getStatus(), exception.code, this.message),
        host,
      );
      return;
    }
    super.catch(exception, host);
  }
}
