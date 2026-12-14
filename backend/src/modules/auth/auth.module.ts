import { Injectable, Module } from '@nestjs/common';
import { JwtModule } from '@nestjs/jwt';
import { Cron, CronExpression } from '@nestjs/schedule';
import { JobRunner } from '../../infra/jobs/job-runner.service.js';
import { AdminSessionsController } from './admin-sessions.controller.js';
import { AuthController } from './auth.controller.js';
import { AuthGuard } from './auth.guard.js';
import { AuthService } from './auth.service.js';
import { IpPlaceService } from './ip-place.service.js';
import { MeController } from './me.controller.js';
import { OtpService } from './otp.service.js';
import { PasswordService } from './password.service.js';
import { SessionService } from './session.service.js';
import {
  SupabaseExchangeService,
  SupabaseKeysClient,
} from './supabase-exchange.service.js';
import { TokenService } from './token.service.js';

@Injectable()
class AuthJobs {
  constructor(
    private readonly jobs: JobRunner,
    private readonly otp: OtpService,
  ) {}

  @Cron(CronExpression.EVERY_HOUR, { name: 'auth-code-cleanup' })
  cleanUpCodes(): Promise<boolean> {
    return this.jobs.exclusive('auth-code-cleanup', () => this.otp.cleanUp());
  }
}

@Module({
  imports: [JwtModule.register({})],
  controllers: [AuthController, MeController, AdminSessionsController],
  providers: [
    AuthService,
    OtpService,
    PasswordService,
    SessionService,
    TokenService,
    IpPlaceService,
    SupabaseExchangeService,
    SupabaseKeysClient,
    AuthGuard,
    AuthJobs,
  ],
  exports: [AuthGuard, SessionService, TokenService, PasswordService],
})
export class AuthModule {}
