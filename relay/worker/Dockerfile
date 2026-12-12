FROM python:3.12-alpine
WORKDIR /app
COPY relay.py .
USER nobody
EXPOSE 9000
CMD ["python", "-u", "relay.py"]
